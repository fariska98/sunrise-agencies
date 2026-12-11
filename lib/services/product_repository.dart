import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/money.dart';
import '../core/stock_calc.dart';
import '../models/inventory.dart';
import '../models/app_user.dart';
import '../models/catalog_item.dart';
import '../models/product.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'catalog_repository.dart';
import 'inventory_service.dart';
import 'product_csv.dart';

class ImportSummary {
  final int created;
  final int updated;
  final int skipped;
  const ImportSummary(this.created, this.updated, this.skipped);
}

class ProductRepository {
  ProductRepository(this._db, this._audit, this._catalog);
  final FirebaseFirestore _db;
  final AuditService _audit;
  final CatalogRepository _catalog;

  CollectionReference<Map<String, dynamic>> get _products => _db.collection('products');
  CollectionReference<Map<String, dynamic>> get _costs => _db.collection('product_costs');
  CollectionReference<Map<String, dynamic>> get _moves => _db.collection('stock_moves');

  /// Firestore allows 500 writes per batch; each product uses up to 3
  /// (product, purchase rate, stock movement).
  static const _chunk = 150;

  Stream<List<Product>> watchAll() => _products
      .orderBy('nameLower')
      .snapshots()
      .map((q) => q.docs.map(Product.fromDoc).toList());

  /// Admin only: productId -> purchase rate in paise.
  Stream<Map<String, int>> watchCosts() => _costs.snapshots().map((q) => {
        for (final d in q.docs) d.id: (d.data()['purchaseRatePaise'] as num?)?.toInt() ?? 0,
      });

  Future<void> _ensureCodeUnique(String code, {String? exceptId}) async {
    final q = await _products.where('code', isEqualTo: code).limit(2).get();
    if (q.docs.any((d) => d.id != exceptId)) {
      throw AppException('Product code "$code" is already used by another product.');
    }
  }

  /// Creates ([before] == null) or updates a product and its purchase rate.
  Future<void> save({
    required AppUser actor,
    required Product product,
    required int? purchaseRate,
    Product? before,
    int? purchaseRateBefore,
  }) async {
    final code = product.code.trim().toUpperCase();
    await _ensureCodeUnique(code, exceptId: before?.id);

    final ref = before == null ? _products.doc() : _products.doc(before.id);
    final data = {...product.toMap(), 'code': code};
    final batch = _db.batch();

    if (before == null) {
      final opening = product.stockQty == null ? null : roundQty(product.stockQty!);
      batch.set(ref, {
        ...data,
        'stockQty': opening,
        'createdAt': FieldValue.serverTimestamp(),
        'createdBy': actor.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (opening != null) {
        batch.set(
            _moves.doc(),
            stockMoveData(
                actor: actor,
                productId: ref.id,
                product: data,
                type: StockMoveType.opening,
                qty: opening,
                balanceAfter: opening,
                note: 'Set when the product was added'));
      }
      if (purchaseRate != null) batch.set(_costs.doc(ref.id), {'purchaseRatePaise': purchaseRate});
      _audit.addToBatch(
        batch,
        _audit.entry(
          actor: actor,
          action: 'product.create',
          entityType: 'product',
          entityId: ref.id,
          summary: 'Added product $code – ${product.name}',
          after: {...data, 'purchaseRatePaise': purchaseRate},
        ),
      );
    } else {
      final beforeMap = {...before.toMap(), 'purchaseRatePaise': purchaseRateBefore};
      final afterMap = {...data, 'purchaseRatePaise': purchaseRate};
      final (b, a) = AuditService.diff(beforeMap, afterMap);
      if (b.isEmpty) return;

      batch.update(ref, {...data, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid});
      if (purchaseRate != purchaseRateBefore) {
        if (purchaseRate == null) {
          batch.delete(_costs.doc(ref.id));
        } else {
          batch.set(_costs.doc(ref.id), {'purchaseRatePaise': purchaseRate});
        }
      }
      const priceKeys = {'sellingRatePaise', 'wholesaleRatePaise', 'minSellingRatePaise', 'purchaseRatePaise'};
      final priceChanged = a.keys.any(priceKeys.contains);
      _audit.addToBatch(
        batch,
        _audit.entry(
          actor: actor,
          action: priceChanged ? 'product.price_change' : 'product.update',
          entityType: 'product',
          entityId: ref.id,
          summary: priceChanged
              ? 'Changed prices of $code – ${product.name}'
              : 'Updated product $code – ${product.name}',
          before: b,
          after: a,
        ),
      );
    }
    await batch.commit();
  }

  Future<void> setActive(AppUser actor, Product p, bool active) async {
    final batch = _db.batch()
      ..update(_products.doc(p.id), {'active': active, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid});
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: active ? 'product.activate' : 'product.deactivate',
        entityType: 'product',
        entityId: p.id,
        summary: '${active ? 'Activated' : 'Deactivated'} product ${p.code} – ${p.name}',
        before: {'active': p.active},
        after: {'active': active},
      ),
    );
    await batch.commit();
  }

  /// Imports parsed rows. Unknown categories/brands are created. Rows whose
  /// code already exists are updated when [updateExisting], otherwise skipped.
  Future<ImportSummary> import({
    required AppUser actor,
    required List<ProductDraft> drafts,
    required List<Product> existing,
    required List<CatalogItem> categories,
    required List<CatalogItem> brands,
    required bool updateExisting,
  }) async {
    final catIds = {for (final c in categories) c.name.toLowerCase(): c.id};
    final brandIds = {for (final b in brands) b.name.toLowerCase(): b.id};
    final byCode = {for (final p in existing) p.code.toUpperCase(): p};

    Future<String?> resolve(String? name, Map<String, String> ids, CatalogKind kind) async {
      if (name == null) return null;
      final key = name.toLowerCase();
      return ids[key] ??= await _catalog.add(actor, kind, name);
    }

    var created = 0, updated = 0, skipped = 0;
    for (var i = 0; i < drafts.length; i += _chunk) {
      final batch = _db.batch();
      for (final d in drafts.skip(i).take(_chunk)) {
        final existingProduct = byCode[d.code];
        if (existingProduct != null && !updateExisting) {
          skipped++;
          continue;
        }
        final product = Product(
          id: existingProduct?.id ?? '',
          name: d.name,
          code: d.code,
          sku: d.sku,
          categoryId: await resolve(d.category, catIds, CatalogKind.category) ?? existingProduct?.categoryId,
          brandId: await resolve(d.brand, brandIds, CatalogKind.brand) ?? existingProduct?.brandId,
          description: d.description,
          unit: d.unit,
          sellingRate: d.sellingRate,
          wholesaleRate: d.wholesaleRate,
          minSellingRate: d.minSellingRate,
          stockQty: d.stockQty ?? existingProduct?.stockQty,
          active: d.active ?? existingProduct?.active ?? true,
        );
        final ref = existingProduct == null ? _products.doc() : _products.doc(existingProduct.id);
        // A stock column in the file sets the count, recorded as opening
        // stock (new product) or an adjustment (existing product).
        final stock = d.stockQty == null ? null : roundQty(d.stockQty!);
        final stockChange = stock != null && stock != existingProduct?.stockQty;
        if (existingProduct == null) {
          batch.set(ref, {
            ...product.toMap(),
            'stockQty': stock,
            'createdAt': FieldValue.serverTimestamp(),
            'createdBy': actor.uid,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          created++;
        } else {
          batch.update(ref, {
            ...product.toMap(),
            if (stockChange) 'stockQty': stock,
            'updatedAt': FieldValue.serverTimestamp(),
            'updatedBy': actor.uid,
          });
          updated++;
        }
        if (stockChange) {
          final opening = existingProduct?.stockQty == null;
          batch.set(
              _moves.doc(),
              stockMoveData(
                  actor: actor,
                  productId: ref.id,
                  product: product.toMap(),
                  type: opening ? StockMoveType.opening : StockMoveType.adjust,
                  qty: stock - (existingProduct?.stockQty ?? 0),
                  balanceAfter: stock,
                  note: 'Product import'));
        }
        if (d.purchaseRate != null) batch.set(_costs.doc(ref.id), {'purchaseRatePaise': d.purchaseRate});
      }
      await batch.commit();
    }

    await _logBulk(actor, 'product.import', 'Imported products from CSV: $created added, $updated updated, $skipped skipped');
    return ImportSummary(created, updated, skipped);
  }

  /// Changes selling and/or wholesale rates of [products] by [percent].
  Future<int> bulkPriceUpdate({
    required AppUser actor,
    required List<Product> products,
    required double percent,
    required bool selling,
    required bool wholesale,
    required int roundTo,
  }) async {
    var changed = 0;
    for (var i = 0; i < products.length; i += 400) {
      final batch = _db.batch();
      for (final p in products.skip(i).take(400)) {
        final next = p.copyWith(
          sellingRate: selling ? Money.adjustByPercent(p.sellingRate, percent, roundTo: roundTo) : null,
          wholesaleRate: wholesale ? Money.adjustByPercent(p.wholesaleRate, percent, roundTo: roundTo) : null,
        );
        if (next.sellingRate == p.sellingRate && next.wholesaleRate == p.wholesaleRate) continue;
        batch.update(_products.doc(p.id), {
          'sellingRatePaise': next.sellingRate,
          'wholesaleRatePaise': next.wholesaleRate,
          'updatedAt': FieldValue.serverTimestamp(),
          'updatedBy': actor.uid,
        });
        changed++;
      }
      await batch.commit();
    }
    final which = [if (selling) 'selling', if (wholesale) 'wholesale'].join(' & ');
    await _logBulk(
      actor,
      'product.bulk_price_change',
      'Bulk price update: ${percent > 0 ? '+' : ''}$percent% on $which rate of $changed products',
      after: {
        'percent': percent,
        'fields': which,
        'roundToPaise': roundTo,
        'productIds': products.map((p) => p.id).take(500).toList(),
      },
    );
    return changed;
  }

  Future<void> _logBulk(AppUser actor, String action, String summary, {Map<String, dynamic>? after}) =>
      _db.collection('audit_logs').add(_audit.entry(
            actor: actor,
            action: action,
            entityType: 'product',
            entityId: '*',
            summary: summary,
            after: after,
          ));
}
