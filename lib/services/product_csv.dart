import 'package:csv/csv.dart';

import '../core/money.dart';
import '../models/product.dart';

/// One product row from an import file, validated but not yet saved.
class ProductDraft {
  final int line;
  final String name;
  final String code;
  final String? sku;
  final String? category;
  final String? brand;
  final String unit;
  final String description;
  final int? purchaseRate;
  final int sellingRate;
  final int wholesaleRate;
  final int? minSellingRate;
  final num? stockQty;

  /// From the optional Status column; null = keep existing / default active.
  final bool? active;

  const ProductDraft({
    required this.line,
    required this.name,
    required this.code,
    required this.unit,
    required this.sellingRate,
    required this.wholesaleRate,
    this.sku,
    this.category,
    this.brand,
    this.description = '',
    this.purchaseRate,
    this.minSellingRate,
    this.stockQty,
    this.active,
  });
}

class ProductCsvResult {
  final List<ProductDraft> drafts;
  final List<String> errors;
  const ProductCsvResult(this.drafts, this.errors);
}

/// Parses product CSV files exported from Excel or Google Sheets.
///
/// Required columns: name, code, selling rate. Header matching ignores case,
/// spaces and punctuation, and accepts common aliases (e.g. "MRP", "Brand Name").
abstract final class ProductCsv {
  static const templateHeader = [
    'Name', 'Code', 'SKU', 'Category', 'Brand', 'Unit', 'Description',
    'Purchase Rate', 'Selling Rate', 'Wholesale Rate', 'Minimum Selling Rate', 'Stock Quantity', 'Status',
  ];

  static const _aliases = <String, List<String>>{
    'name': ['name', 'productname', 'product', 'itemname', 'item'],
    'code': ['code', 'productcode', 'itemcode'],
    'sku': ['sku'],
    'category': ['category', 'categoryname'],
    'brand': ['brand', 'brandname', 'make'],
    'unit': ['unit', 'uom'],
    'description': ['description', 'desc', 'details'],
    'purchase': ['purchaserate', 'purchaseprice', 'cost', 'costprice', 'purchase'],
    'selling': ['sellingrate', 'sellingprice', 'rate', 'price', 'mrp', 'retailrate'],
    'wholesale': ['wholesalerate', 'wholesaleprice', 'wholesale'],
    'minSelling': ['minimumsellingrate', 'minsellingrate', 'minrate', 'minimumrate'],
    'stock': ['stockquantity', 'stock', 'stockqty', 'qty', 'quantity'],
    'status': ['status', 'active'],
  };

  static String template() => csv.encode([
        templateHeader,
        ['PVC Pipe 1 inch', 'PVC-100', '', 'Pipes & Fittings', 'Supreme', 'Meter', '', '42', '55', '50', '48', '200', 'Active'],
      ]);

  static ProductCsvResult parse(String text) {
    final rows = csv
        .decode(text.replaceFirst('﻿', ''))
        .where((r) => r.any((c) => c.toString().trim().isNotEmpty))
        .toList();
    if (rows.isEmpty) return const ProductCsvResult([], ['The file is empty.']);

    final col = <String, int>{};
    final header = rows.first.map((c) => _norm(c.toString())).toList();
    _aliases.forEach((key, names) {
      final i = header.indexWhere(names.contains);
      if (i >= 0) col[key] = i;
    });
    final missing = ['name', 'code', 'selling'].where((k) => !col.containsKey(k)).toList();
    if (missing.isNotEmpty) {
      return ProductCsvResult(const [], [
        'Missing required column(s): ${missing.map((k) => const {'name': 'Name', 'code': 'Code', 'selling': 'Selling Rate'}[k]).join(', ')}.',
      ]);
    }

    final drafts = <ProductDraft>[];
    final errors = <String>[];
    final seenCodes = <String>{};

    for (var r = 1; r < rows.length; r++) {
      final row = rows[r];
      final line = r + 1;
      String cell(String key) {
        final i = col[key];
        return (i == null || i >= row.length) ? '' : row[i].toString().trim();
      }

      final rowErrors = <String>[];
      final name = cell('name');
      final code = cell('code').toUpperCase();
      if (name.isEmpty) rowErrors.add('name is empty');
      if (code.isEmpty) {
        rowErrors.add('code is empty');
      } else if (!seenCodes.add(code)) {
        rowErrors.add('code $code appears more than once in the file');
      }

      int? money(String key, {bool required = false}) {
        final raw = cell(key);
        if (raw.isEmpty) {
          if (required) rowErrors.add('${_labels[key]} is empty');
          return null;
        }
        final v = Money.parse(raw);
        if (v == null) rowErrors.add('${_labels[key]} "$raw" is not a valid amount');
        return v;
      }

      final selling = money('selling', required: true);
      final wholesale = money('wholesale');
      final purchase = money('purchase');
      final minSelling = money('minSelling');

      num? stock;
      final stockRaw = cell('stock');
      if (stockRaw.isNotEmpty) {
        stock = num.tryParse(stockRaw);
        if (stock == null) rowErrors.add('stock "$stockRaw" is not a number');
      }

      bool? active;
      final statusRaw = cell('status').toLowerCase();
      if (statusRaw.isNotEmpty) {
        if (const ['active', 'yes', 'y', 'true', '1'].contains(statusRaw)) {
          active = true;
        } else if (const ['inactive', 'no', 'n', 'false', '0'].contains(statusRaw)) {
          active = false;
        } else {
          rowErrors.add('status "${cell('status')}" must be Active or Inactive');
        }
      }

      final unitRaw = cell('unit');
      final unit = productUnits.firstWhere(
        (u) => u.toLowerCase() == unitRaw.toLowerCase(),
        orElse: () => unitRaw.isEmpty ? 'Piece' : _title(unitRaw),
      );

      if (rowErrors.isNotEmpty) {
        errors.add('Row $line: ${rowErrors.join('; ')}.');
        continue;
      }
      drafts.add(ProductDraft(
        line: line,
        name: name,
        code: code,
        sku: cell('sku').isEmpty ? null : cell('sku'),
        category: cell('category').isEmpty ? null : cell('category'),
        brand: cell('brand').isEmpty ? null : cell('brand'),
        unit: unit,
        description: cell('description'),
        purchaseRate: purchase,
        sellingRate: selling!,
        wholesaleRate: wholesale ?? selling,
        minSellingRate: minSelling,
        stockQty: stock,
        active: active,
      ));
    }
    return ProductCsvResult(drafts, errors);
  }

  static const _labels = {
    'selling': 'selling rate',
    'wholesale': 'wholesale rate',
    'purchase': 'purchase rate',
    'minSelling': 'minimum selling rate',
  };

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String _title(String s) => s[0].toUpperCase() + s.substring(1).toLowerCase();
}
