// Billing arithmetic, mirrored from functions/src/calc.ts so editors can show
// live totals. Both are tested against test/billing_vectors.json. The Cloud
// Function recomputes everything on save; its result is what gets stored.
//
// All money is integer paise. Quantities are handled in thousandths so
// decimal quantities (kg, metre) stay exact.

class CalcError implements Exception {
  CalcError(this.message);
  final String message;
  @override
  String toString() => message;
}

enum RateType {
  selling,
  wholesale;

  static RateType fromName(String? v) => v == 'wholesale' ? RateType.wholesale : RateType.selling;
  String get label => this == RateType.wholesale ? 'Wholesale' : 'Retail';
}

abstract final class BillLimits {
  static const maxQty = 10000;
  static const maxRatePaise = 100000000;
  static const maxLinePaise = 1000000000;
  static const maxLines = 200;
}

/// The product fields that pricing needs.
class PricedProduct {
  const PricedProduct({
    required this.id,
    required this.code,
    required this.name,
    required this.unit,
    required this.sellingRatePaise,
    required this.wholesaleRatePaise,
    this.minSellingRatePaise,
    this.active = true,
  });
  final String id;
  final String code;
  final String name;
  final String unit;
  final int sellingRatePaise;
  final int wholesaleRatePaise;
  final int? minSellingRatePaise;
  final bool active;

  int rateFor(RateType t) => t == RateType.wholesale ? wholesaleRatePaise : sellingRatePaise;
}

class LineInput {
  const LineInput({required this.productId, required this.qty, this.discountPercent = 0, this.ratePaise});
  final String productId;
  final num qty;
  final num discountPercent;

  /// Admin-only manual rate.
  final int? ratePaise;

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'qty': qty,
        'discountPercent': discountPercent,
        if (ratePaise != null) 'ratePaise': ratePaise,
      };
}

class PricingRules {
  const PricingRules({required this.isAdmin, required this.maxDiscountPercent, this.allowInactive = const {}});
  final bool isAdmin;
  final num maxDiscountPercent;

  /// Products already on the document being edited may be inactive.
  final Set<String> allowInactive;
}

/// One computed bill line, as stored on orders and invoices.
class LineItem {
  const LineItem({
    required this.productId,
    required this.code,
    required this.name,
    required this.unit,
    required this.qty,
    required this.ratePaise,
    required this.discountPercent,
    required this.grossPaise,
    required this.discountPaise,
    required this.lineTotalPaise,
  });

  final String productId;
  final String code;
  final String name;
  final String unit;
  final num qty;
  final int ratePaise;
  final num discountPercent;
  final int grossPaise;
  final int discountPaise;
  final int lineTotalPaise;

  factory LineItem.fromMap(Map<String, dynamic> m) => LineItem(
        productId: m['productId'] as String? ?? '',
        code: m['code'] as String? ?? '',
        name: m['name'] as String? ?? '',
        unit: m['unit'] as String? ?? '',
        qty: m['qty'] as num? ?? 0,
        ratePaise: (m['ratePaise'] as num?)?.toInt() ?? 0,
        discountPercent: m['discountPercent'] as num? ?? 0,
        grossPaise: (m['grossPaise'] as num?)?.toInt() ?? 0,
        discountPaise: (m['discountPaise'] as num?)?.toInt() ?? 0,
        lineTotalPaise: (m['lineTotalPaise'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'code': code,
        'name': name,
        'unit': unit,
        'qty': qty,
        'ratePaise': ratePaise,
        'discountPercent': discountPercent,
        'grossPaise': grossPaise,
        'discountPaise': discountPaise,
        'lineTotalPaise': lineTotalPaise,
      };
}

LineItem computeLine(PricedProduct p, LineInput input, RateType rateType, PricingRules rules) {
  final label = '${p.code} ${p.name}';
  if (!p.active && !rules.allowInactive.contains(p.id)) throw CalcError('$label is inactive.');

  final qty = input.qty.toDouble();
  if (!qty.isFinite) throw CalcError('Enter a quantity for $label.');
  final qtyMilli = (qty * 1000).round();
  if (qtyMilli <= 0) throw CalcError('Enter a quantity for $label.');
  if (qty > BillLimits.maxQty) throw CalcError('Quantity for $label is too large.');
  if ((qty * 1000 - qtyMilli).abs() > 1e-6) throw CalcError('Quantity for $label can have at most 3 decimals.');

  var rate = p.rateFor(rateType);
  if (input.ratePaise != null) {
    if (!rules.isAdmin) throw CalcError('Only an admin can change the rate.');
    rate = input.ratePaise!;
  }
  if (rate < 0 || rate > BillLimits.maxRatePaise) throw CalcError('Invalid rate for $label.');
  if (rate == 0 && !rules.isAdmin) throw CalcError('$label has no price set.');

  final pct = input.discountPercent.toDouble();
  if (!pct.isFinite) throw CalcError('Discount for $label must be 0–100% with at most 2 decimals.');
  final pctBp = (pct * 100).round();
  if (pctBp < 0 || pctBp > 10000 || (pct * 100 - pctBp).abs() > 1e-6) {
    throw CalcError('Discount for $label must be 0–100% with at most 2 decimals.');
  }
  if (!rules.isAdmin) {
    if (pctBp > (rules.maxDiscountPercent * 100).round()) {
      throw CalcError('Discount for $label exceeds the allowed ${_pct(rules.maxDiscountPercent)}%.');
    }
    final min = p.minSellingRatePaise;
    if (min != null && rate * (10000 - pctBp) < min * 10000) {
      throw CalcError('$label cannot be sold below its minimum rate.');
    }
  }

  final gross = (qtyMilli * rate / 1000).round();
  if (gross > BillLimits.maxLinePaise) throw CalcError('Line amount for $label is too large.');
  final discount = (gross * pctBp / 10000).round();

  return LineItem(
    productId: p.id,
    code: p.code,
    name: p.name,
    unit: p.unit,
    qty: _clean(qtyMilli / 1000),
    ratePaise: rate,
    discountPercent: _clean(pctBp / 100),
    grossPaise: gross,
    discountPaise: discount,
    lineTotalPaise: gross - discount,
  );
}

/// Highest discount % a salesman may give on [p] at [rate]: the lower of the
/// global limit and the minimum-selling-rate floor.
num maxDiscountFor(PricedProduct p, int rate, PricingRules rules) {
  if (rules.isAdmin) return 100;
  num cap = rules.maxDiscountPercent;
  final min = p.minSellingRatePaise;
  if (min != null && rate > 0) {
    final floorBp = ((rate - min) * 10000 / rate).floor();
    cap = cap < floorBp / 100 ? cap : (floorBp < 0 ? 0 : floorBp / 100);
  }
  return cap;
}

class Totals {
  const Totals({
    required this.subtotalPaise,
    required this.itemDiscountPaise,
    required this.extraDiscountPaise,
    required this.discountPaise,
    required this.additionalChargesPaise,
    required this.grandTotalPaise,
  });
  final int subtotalPaise;
  final int itemDiscountPaise;
  final int extraDiscountPaise;
  final int discountPaise;
  final int additionalChargesPaise;
  final int grandTotalPaise;

  static const zero = Totals(
      subtotalPaise: 0, itemDiscountPaise: 0, extraDiscountPaise: 0, discountPaise: 0, additionalChargesPaise: 0, grandTotalPaise: 0);

  Map<String, int> toMap() => {
        'subtotalPaise': subtotalPaise,
        'itemDiscountPaise': itemDiscountPaise,
        'extraDiscountPaise': extraDiscountPaise,
        'discountPaise': discountPaise,
        'additionalChargesPaise': additionalChargesPaise,
        'grandTotalPaise': grandTotalPaise,
      };
}

/// Grand Total = Subtotal − Discount + Additional Charges (FRD §4.7).
Totals computeTotals(List<({int grossPaise, int discountPaise})> lines, {int extraDiscountPaise = 0, int additionalChargesPaise = 0}) {
  if (extraDiscountPaise < 0) throw CalcError('Invalid discount.');
  if (additionalChargesPaise < 0 || additionalChargesPaise > BillLimits.maxLinePaise) {
    throw CalcError('Invalid additional charges.');
  }
  final subtotal = lines.fold<int>(0, (s, l) => s + l.grossPaise);
  final itemDiscount = lines.fold<int>(0, (s, l) => s + l.discountPaise);
  if (extraDiscountPaise > subtotal - itemDiscount) throw CalcError('Discount cannot exceed the bill amount.');
  final discount = itemDiscount + extraDiscountPaise;
  return Totals(
    subtotalPaise: subtotal,
    itemDiscountPaise: itemDiscount,
    extraDiscountPaise: extraDiscountPaise,
    discountPaise: discount,
    additionalChargesPaise: additionalChargesPaise,
    grandTotalPaise: subtotal - discount + additionalChargesPaise,
  );
}

Totals totalsOf(List<LineItem> lines, {int extraDiscountPaise = 0, int additionalChargesPaise = 0}) => computeTotals(
      [for (final l in lines) (grossPaise: l.grossPaise, discountPaise: l.discountPaise)],
      extraDiscountPaise: extraDiscountPaise,
      additionalChargesPaise: additionalChargesPaise,
    );

enum PaymentStatus {
  paid,
  partial,
  unpaid;

  static PaymentStatus fromName(String? v) =>
      PaymentStatus.values.firstWhere((s) => s.name == v, orElse: () => PaymentStatus.unpaid);
  String get label => switch (this) { paid => 'Paid', partial => 'Partially paid', unpaid => 'Unpaid' };
}

PaymentStatus paymentStatus(int grandTotalPaise, int paidPaise) {
  if (paidPaise >= grandTotalPaise) return PaymentStatus.paid;
  return paidPaise == 0 ? PaymentStatus.unpaid : PaymentStatus.partial;
}

/// Indian financial year (April–March) of [date], evaluated in IST, e.g. "26-27".
String financialYear(DateTime date) {
  final ist = date.toUtc().add(const Duration(minutes: 330));
  final start = ist.month >= 4 ? ist.year : ist.year - 1;
  String yy(int n) => (n % 100).toString().padLeft(2, '0');
  return '${yy(start)}-${yy(start + 1)}';
}

String documentNumber(String prefix, String fy, int seq) => '$prefix/$fy/${seq.toString().padLeft(4, '0')}';

/// 2.0 -> 2, 2.5 -> 2.5 (so JSON and display match the server's numbers).
num _clean(double v) => v == v.truncateToDouble() ? v.toInt() : v;

String _pct(num v) => v == v.truncate() ? v.truncate().toString() : v.toString();

/// "4", "2.5", "0.125" – quantities without trailing zeros.
String formatQty(num q) => _pct(q);
