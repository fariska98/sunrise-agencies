import 'package:cloud_firestore/cloud_firestore.dart';

/// Why stock changed. Admin entries: opening, stockIn, stockOut, adjust.
/// The billing engine writes sale, saleEdit, saleCancel, returnIn, returnCancel.
enum StockMoveType {
  opening('Opening stock'),
  stockIn('Stock in'),
  stockOut('Stock out'),
  adjust('Adjustment'),
  sale('Sale'),
  saleEdit('Invoice edited'),
  saleCancel('Invoice cancelled'),
  returnIn('Return'),
  returnCancel('Return cancelled');

  const StockMoveType(this.label);
  final String label;

  static StockMoveType fromName(String? v) =>
      StockMoveType.values.firstWhere((t) => t.name == v, orElse: () => StockMoveType.adjust);

  /// Entries the admin makes by hand on the Inventory screen.
  static const manual = [opening, stockIn, stockOut, adjust];

  /// Opening and adjustment set the count; the rest add or remove.
  bool get setsCount => this == opening || this == adjust;
}

/// One stock movement (`stock_moves/{id}`). [qty] is signed: + in, − out.
class StockMove {
  const StockMove({
    required this.id,
    required this.productId,
    required this.productCode,
    required this.productName,
    required this.unit,
    required this.type,
    required this.qty,
    required this.balanceAfter,
    required this.date,
    required this.userName,
    this.note = '',
    this.refType,
    this.refId,
    this.refNumber,
  });

  final String id;
  final String productId;
  final String productCode;
  final String productName;
  final String unit;
  final StockMoveType type;
  final num qty;
  final num balanceAfter;
  final DateTime date;
  final String userName;
  final String note;
  final String? refType;
  final String? refId;
  final String? refNumber;

  factory StockMove.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    final at = d['date'];
    return StockMove(
      id: doc.id,
      productId: d['productId'] as String? ?? '',
      productCode: d['productCode'] as String? ?? '',
      productName: d['productName'] as String? ?? '',
      unit: d['unit'] as String? ?? '',
      type: StockMoveType.fromName(d['type'] as String?),
      qty: d['qty'] as num? ?? 0,
      balanceAfter: d['balanceAfter'] as num? ?? 0,
      date: at is Timestamp ? at.toDate() : DateTime.fromMillisecondsSinceEpoch(0),
      userName: d['userName'] as String? ?? '',
      note: d['note'] as String? ?? '',
      refType: d['refType'] as String?,
      refId: d['refId'] as String?,
      refNumber: d['refNumber'] as String?,
    );
  }

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    return productName.toLowerCase().contains(s) ||
        productCode.toLowerCase().contains(s) ||
        (refNumber?.toLowerCase().contains(s) ?? false) ||
        note.toLowerCase().contains(s) ||
        userName.toLowerCase().contains(s);
  }
}

/// `settings/system`: billing engine and inventory switches.
class SystemSettings {
  const SystemSettings({this.serverBilling = false, this.inventoryEnabled = false, this.lowStockLevel = 5});

  /// Cloud Functions do all billing writes (Blaze plan).
  final bool serverBilling;

  /// Bills take stock out and returns put it back.
  final bool inventoryEnabled;

  /// Default "low stock" level for products without their own reorder level.
  final num lowStockLevel;

  factory SystemSettings.fromMap(Map<String, dynamic>? d) => SystemSettings(
        serverBilling: d?['serverBilling'] == true,
        inventoryEnabled: d?['inventoryEnabled'] == true,
        lowStockLevel: d?['lowStockLevel'] as num? ?? 5,
      );
}
