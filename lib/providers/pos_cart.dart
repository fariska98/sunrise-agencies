import 'package:flutter/foundation.dart';

import '../core/billing_calc.dart';

/// One line in the billing-counter cart.
class PosLine {
  PosLine(this.productId, {this.qty = 1, this.discountPercent = 0, this.ratePaise});
  final String productId;
  num qty;
  num discountPercent;

  /// Admin-only manual rate; null = the shop's price list.
  int? ratePaise;

  LineInput input({required bool admin}) => LineInput(
        productId: productId,
        qty: qty,
        discountPercent: discountPercent,
        ratePaise: admin ? ratePaise : null,
      );
}

/// The cart priced with the same rules the server uses.
class PosBill {
  const PosBill(this.items, this.errors, this.totals);
  final List<LineItem?> items;
  final List<String?> errors;
  final Totals totals;

  bool get ok => items.isNotEmpty && errors.every((e) => e == null);
  String? get firstError => errors.whereType<String>().firstOrNull;
  int get count => items.length;
}

PosBill priceCart(
  List<PosLine> lines,
  PricedProduct? Function(String id) product,
  RateType rateType,
  PricingRules rules,
) {
  final items = <LineItem?>[];
  final errors = <String?>[];
  for (final l in lines) {
    final p = product(l.productId);
    if (p == null) {
      items.add(null);
      errors.add('A product in the bill is no longer available. Remove it.');
      continue;
    }
    try {
      items.add(computeLine(p, l.input(admin: rules.isAdmin), rateType, rules));
      errors.add(null);
    } on CalcError catch (e) {
      items.add(null);
      errors.add(e.message);
    }
  }
  return PosBill(items, errors, totalsOf(items.whereType<LineItem>().toList()));
}

/// Billing-counter cart: the shop and the items picked so far. Kept app-wide so
/// it survives moving between screens; emptied when a different user signs in.
class PosCart extends ChangeNotifier {
  String? _owner;
  String? _customerId;
  final List<PosLine> _lines = [];

  String? get customerId => _customerId;
  List<PosLine> get lines => List.unmodifiable(_lines);
  bool get hasLines => _lines.isNotEmpty;

  /// Called by ProxyProvider during build: must not notify.
  void bind(String? uid) {
    if (uid == _owner) return;
    _owner = uid;
    _customerId = null;
    _lines.clear();
  }

  PosLine? lineOf(String productId) => _lines.where((l) => l.productId == productId).firstOrNull;
  num qtyOf(String productId) => lineOf(productId)?.qty ?? 0;

  void setShop(String? customerId) {
    if (customerId == _customerId) return;
    _customerId = customerId;
    notifyListeners();
  }

  /// Adds one of [productId], or one more if it is already in the cart.
  void add(String productId) {
    final l = lineOf(productId);
    if (l == null) {
      _lines.add(PosLine(productId));
    } else {
      l.qty += 1;
    }
    notifyListeners();
  }

  /// Changes the quantity by [by]; a line that drops to zero or below is removed.
  void step(String productId, num by) {
    final l = lineOf(productId);
    if (l == null) return;
    if (l.qty + by <= 0) {
      _lines.remove(l);
    } else {
      l.qty += by;
    }
    notifyListeners();
  }

  void update(String productId, {required num qty, required num discountPercent, int? ratePaise}) {
    final l = lineOf(productId);
    if (l == null) return;
    l
      ..qty = qty
      ..discountPercent = discountPercent
      ..ratePaise = ratePaise;
    notifyListeners();
  }

  void remove(String productId) {
    _lines.removeWhere((l) => l.productId == productId);
    notifyListeners();
  }

  /// Empties the cart and forgets the shop, ready for the next bill.
  void clear() {
    _customerId = null;
    _lines.clear();
    notifyListeners();
  }
}
