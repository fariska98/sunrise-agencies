import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/stock_calc.dart';
import '../models/app_user.dart';
import '../models/inventory.dart';
import '../models/product.dart';
import 'audit_service.dart';
import 'auth_service.dart';

/// The `stock_moves` document for one change of a product's stock.
/// Shared by the Inventory screen, product import and the billing engine
/// (mirrored in functions/src/stock.ts).
Map<String, dynamic> stockMoveData({
  required AppUser actor,
  required String productId,
  required Map<String, dynamic> product,
  required StockMoveType type,
  required num qty,
  required num balanceAfter,
  DateTime? date,
  String note = '',
  String? refType,
  String? refId,
  String? refNumber,
}) =>
    {
      'productId': productId,
      'productCode': product['code'] ?? '',
      'productName': product['name'] ?? '',
      'unit': product['unit'] ?? '',
      'type': type.name,
      'qty': roundQty(qty),
      'balanceAfter': roundQty(balanceAfter),
      'date': date == null ? FieldValue.serverTimestamp() : Timestamp.fromDate(date),
      'note': note,
      'refType': refType,
      'refId': refId,
      'refNumber': refNumber,
      'userId': actor.uid,
      'userName': actor.name,
      'at': FieldValue.serverTimestamp(),
    };

/// Inventory (FRD §4.13): opening stock, stock in / out, adjustments and the
/// stock history. Admin only. Sales and returns move stock through the
/// billing engine when inventory is switched on.
class InventoryService {
  InventoryService(this._db, this._audit);
  final FirebaseFirestore _db;
  final AuditService _audit;

  DocumentReference<Map<String, dynamic>> get _system => _db.doc('settings/system');
  CollectionReference<Map<String, dynamic>> get _moves => _db.collection('stock_moves');

  Stream<SystemSettings> watchSystem() => _system.snapshots().map((d) => SystemSettings.fromMap(d.data()));

  Future<void> setEnabled(AppUser actor, bool on) async {
    final batch = _db.batch()
      ..set(_system, {'inventoryEnabled': on, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid},
          SetOptions(merge: true));
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: on ? 'inventory.enable' : 'inventory.disable',
        entityType: 'settings',
        entityId: 'system',
        summary: on ? 'Turned on inventory: bills now take stock out' : 'Turned off inventory',
        after: {'inventoryEnabled': on},
      ),
    );
    await batch.commit();
  }

  Future<void> setLowStockLevel(AppUser actor, num before, num level) async {
    if (level < 0) throw AppException('Enter a level of 0 or more.');
    final batch = _db.batch()
      ..set(_system, {'lowStockLevel': level, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid},
          SetOptions(merge: true));
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: 'inventory.low_stock_level',
        entityType: 'settings',
        entityId: 'system',
        summary: 'Default low-stock level set to $level',
        before: {'lowStockLevel': before},
        after: {'lowStockLevel': level},
      ),
    );
    await batch.commit();
  }

  /// Records a manual stock entry. For [StockMoveType.opening] and
  /// [StockMoveType.adjust], [qty] is the counted stock; for stock in / out
  /// it is the quantity moved. Returns the new stock.
  Future<num> record(
    AppUser actor,
    Product product,
    StockMoveType type, {
    required num qty,
    String note = '',
    DateTime? date,
  }) async {
    if (!actor.isAdmin) throw AppException('Only an admin can change stock.');
    if (!StockMoveType.manual.contains(type)) throw AppException('Invalid stock entry.');
    final q = roundQty(qty);
    if (!q.isFinite || q < 0 || (!type.setsCount && q == 0)) throw AppException('Enter a valid quantity.');
    if (type == StockMoveType.adjust && note.trim().isEmpty) throw AppException('Enter a reason for the adjustment.');
    final ref = _db.doc('products/${product.id}');
    return _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) throw AppException('Product not found.');
      final d = snap.data()!;
      final current = d['stockQty'] as num?;
      if (type == StockMoveType.opening && current != null) {
        throw AppException('Opening stock is already set. Use Stock in or Adjustment.');
      }
      final base = current ?? 0;
      final next = roundQty(switch (type) {
        StockMoveType.stockIn => base + q,
        StockMoveType.stockOut => base - q,
        _ => q,
      });
      final change = roundQty(next - base);
      if (type == StockMoveType.adjust && change == 0 && current != null) {
        throw AppException('The count is the same as the current stock.');
      }
      tx.update(ref, {'stockQty': next, 'stockUpdatedAt': FieldValue.serverTimestamp()});
      tx.set(
          _moves.doc(),
          stockMoveData(
              actor: actor,
              productId: product.id,
              product: d,
              type: type,
              qty: change,
              balanceAfter: next,
              date: date,
              note: note.trim().length > 300 ? note.trim().substring(0, 300) : note.trim()));
      _audit.addToTransaction(
          tx,
          _audit.entry(
            actor: actor,
            action: 'stock.${type.name}',
            entityType: 'product',
            entityId: product.id,
            summary: '${type.label}: ${product.code} – ${product.name} '
                '${change >= 0 ? '+' : ''}${_q(change)} → ${_q(next)} ${product.unit}'
                '${note.trim().isEmpty ? '' : ' (${note.trim()})'}',
            before: {'stockQty': current},
            after: {'stockQty': next},
          ));
      return next;
    });
  }

  /// Stops tracking a product's stock (clears the figure).
  Future<void> stopTracking(AppUser actor, Product product) async {
    final batch = _db.batch()
      ..update(_db.doc('products/${product.id}'), {'stockQty': null, 'stockUpdatedAt': FieldValue.serverTimestamp()});
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: 'stock.untrack',
        entityType: 'product',
        entityId: product.id,
        summary: 'Stopped tracking stock of ${product.code} – ${product.name}',
        before: {'stockQty': product.stockQty},
        after: {'stockQty': null},
      ),
    );
    await batch.commit();
  }

  /// Movements of one product, newest first.
  Stream<List<StockMove>> forProduct(String productId, {int limit = 300}) => _moves
      .where('productId', isEqualTo: productId)
      .orderBy('date', descending: true)
      .limit(limit)
      .snapshots()
      .map((q) => q.docs.map(StockMove.fromDoc).toList());

  /// All movements in a period, newest first.
  Stream<List<StockMove>> between(DateTime from, DateTime to, {int limit = 2000}) => _moves
      .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
      .where('date', isLessThan: Timestamp.fromDate(to))
      .orderBy('date', descending: true)
      .limit(limit)
      .snapshots()
      .map((q) => q.docs.map(StockMove.fromDoc).toList());

  static String _q(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}
