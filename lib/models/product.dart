import 'package:cloud_firestore/cloud_firestore.dart';

const productUnits = [
  'Piece', 'Box', 'Packet', 'Kg', 'Gram', 'Meter', 'Feet', 'Litre',
  'Set', 'Pair', 'Dozen', 'Roll', 'Bundle', 'Sheet', 'Bag',
];

/// Product master (`products/{id}`). Readable by all active users.
///
/// The purchase rate is deliberately NOT stored here: it lives in the
/// admin-only `product_costs/{id}` collection so salesmen never receive it.
/// All rates are integer paise (see `Money`).
class Product {
  final String id;
  final String name;
  final String code;
  final String? sku;
  final String? categoryId;
  final String? brandId;
  final String description;
  final String unit;
  final int sellingRate;
  final int wholesaleRate;
  final int? minSellingRate;
  /// Current stock. Null = not tracked. Changed only through the Inventory
  /// screen and the billing engine (stock_moves), never by the product form.
  final num? stockQty;

  /// Low-stock level for this product; null = the shop-wide default.
  final num? reorderLevel;
  final bool active;
  final DateTime? updatedAt;

  const Product({
    required this.id,
    required this.name,
    required this.code,
    required this.unit,
    required this.sellingRate,
    required this.wholesaleRate,
    this.sku,
    this.categoryId,
    this.brandId,
    this.description = '',
    this.minSellingRate,
    this.stockQty,
    this.reorderLevel,
    this.active = true,
    this.updatedAt,
  });

  factory Product.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return Product(
      id: doc.id,
      name: d['name'] as String? ?? '',
      code: d['code'] as String? ?? '',
      sku: d['sku'] as String?,
      categoryId: d['categoryId'] as String?,
      brandId: d['brandId'] as String?,
      description: d['description'] as String? ?? '',
      unit: d['unit'] as String? ?? 'Piece',
      sellingRate: (d['sellingRatePaise'] as num?)?.toInt() ?? 0,
      wholesaleRate: (d['wholesaleRatePaise'] as num?)?.toInt() ?? 0,
      minSellingRate: (d['minSellingRatePaise'] as num?)?.toInt(),
      stockQty: d['stockQty'] as num?,
      reorderLevel: d['reorderLevel'] as num?,
      active: d['active'] as bool? ?? true,
      updatedAt: (d['updatedAt'] as Timestamp?)?.toDate(),
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'nameLower': name.toLowerCase(),
        'code': code,
        'sku': sku,
        'categoryId': categoryId,
        'brandId': brandId,
        'description': description,
        'unit': unit,
        'sellingRatePaise': sellingRate,
        'wholesaleRatePaise': wholesaleRate,
        'minSellingRatePaise': minSellingRate,
        'reorderLevel': reorderLevel,
        'active': active,
      };

  /// Fields shown to users when describing a price change in the audit log.
  Map<String, dynamic> priceFields() => {
        'sellingRatePaise': sellingRate,
        'wholesaleRatePaise': wholesaleRate,
        'minSellingRatePaise': minSellingRate,
      };

  Product copyWith({int? sellingRate, int? wholesaleRate, bool? active}) => Product(
        id: id,
        name: name,
        code: code,
        sku: sku,
        categoryId: categoryId,
        brandId: brandId,
        description: description,
        unit: unit,
        sellingRate: sellingRate ?? this.sellingRate,
        wholesaleRate: wholesaleRate ?? this.wholesaleRate,
        minSellingRate: minSellingRate,
        stockQty: stockQty,
        reorderLevel: reorderLevel,
        active: active ?? this.active,
        updatedAt: updatedAt,
      );

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        code.toLowerCase().contains(q) ||
        (sku?.toLowerCase().contains(q) ?? false);
  }
}
