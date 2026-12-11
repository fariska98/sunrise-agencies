// Inventory and returns arithmetic, mirrored in functions/src/calc.ts
// (stockDelta, computeReturn). Quantities are handled in thousandths so
// decimal quantities (kg, metre) stay exact; money is integer paise.

import 'billing_calc.dart';

/// [q] rounded to 3 decimals, as stock is stored.
double roundQty(num q) => (q * 1000).round() / 1000;

int _milli(num q) => (q * 1000).round();

/// Total quantity per product on a bill.
Map<String, int> qtyMilliByProduct(Iterable<LineItem> items) {
  final m = <String, int>{};
  for (final l in items) {
    m[l.productId] = (m[l.productId] ?? 0) + _milli(l.qty);
  }
  return m;
}

/// How much stock changes, per product, when a bill's lines go from [before]
/// to [after]: negative = stock goes out. Products with no change are left out.
Map<String, double> stockDelta(Iterable<LineItem> before, Iterable<LineItem> after) {
  final b = qtyMilliByProduct(before), a = qtyMilliByProduct(after);
  return {
    for (final id in {...b.keys, ...a.keys})
      if ((b[id] ?? 0) != (a[id] ?? 0)) id: ((b[id] ?? 0) - (a[id] ?? 0)) / 1000,
  };
}

/// Stock level of one product.
enum StockLevel { untracked, out, low, ok }

/// A product's stock is tracked once it has a stock figure. [reorderLevel]
/// (the product's own, or the shop-wide default) marks "low".
StockLevel stockLevel(num? stockQty, num reorderLevel) {
  if (stockQty == null) return StockLevel.untracked;
  if (stockQty <= 0) return StockLevel.out;
  if (stockQty <= reorderLevel) return StockLevel.low;
  return StockLevel.ok;
}

// ---------------------------------------------------------------- returns

/// One line to return: [line] is the index of the line on the invoice.
class ReturnInput {
  const ReturnInput({required this.line, required this.qty});
  final int line;
  final num qty;

  Map<String, dynamic> toJson() => {'line': line, 'qty': qty};
}

/// One returned line, as stored on a credit note.
class CreditLine {
  const CreditLine({
    required this.line,
    required this.productId,
    required this.code,
    required this.name,
    required this.unit,
    required this.qty,
    required this.ratePaise,
    required this.amountPaise,
  });
  final int line;
  final String productId;
  final String code;
  final String name;
  final String unit;
  final num qty;

  /// Net rate per unit the shop paid (after line and bill discounts).
  final int ratePaise;
  final int amountPaise;

  factory CreditLine.fromMap(Map<String, dynamic> m) => CreditLine(
        line: (m['line'] as num?)?.toInt() ?? 0,
        productId: m['productId'] as String? ?? '',
        code: m['code'] as String? ?? '',
        name: m['name'] as String? ?? '',
        unit: m['unit'] as String? ?? '',
        qty: m['qty'] as num? ?? 0,
        ratePaise: (m['ratePaise'] as num?)?.toInt() ?? 0,
        amountPaise: (m['amountPaise'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'line': line,
        'productId': productId,
        'code': code,
        'name': name,
        'unit': unit,
        'qty': qty,
        'ratePaise': ratePaise,
        'amountPaise': amountPaise,
      };
}

/// What the shop actually paid for each line: its total after line discount,
/// less its share of the bill discount. Additional charges are not refunded.
List<int> netLineValues(List<LineItem> items, int extraDiscountPaise) {
  final sum = items.fold<int>(0, (s, l) => s + l.lineTotalPaise);
  if (sum <= 0) return [for (final _ in items) 0];
  final values = <int>[];
  var allocated = 0;
  for (var i = 0; i < items.length; i++) {
    // The last line takes the rounding remainder so the shares add up exactly.
    final share = i == items.length - 1
        ? extraDiscountPaise - allocated
        : (extraDiscountPaise * items[i].lineTotalPaise / sum).round();
    allocated += share;
    values.add(items[i].lineTotalPaise - share);
  }
  return values;
}

/// Prices a return against an invoice.
///
/// [returned] is the quantity already returned per line index (as a string
/// key, as stored on the invoice). [creditedPaise] is the value of earlier
/// credit notes; the total credited never exceeds what the lines were worth.
({List<CreditLine> lines, int totalPaise}) computeReturn({
  required List<LineItem> items,
  required int extraDiscountPaise,
  required Map<String, num> returned,
  required int creditedPaise,
  required List<ReturnInput> inputs,
}) {
  if (inputs.isEmpty) throw CalcError('Enter the quantity returned for at least one item.');
  final seen = <int>{};
  final net = netLineValues(items, extraDiscountPaise);
  final lines = <CreditLine>[];
  for (final r in inputs) {
    if (r.line < 0 || r.line >= items.length) throw CalcError('That item is not on this invoice.');
    if (!seen.add(r.line)) throw CalcError('An item is listed twice.');
    final l = items[r.line];
    final label = '${l.code} ${l.name}';
    final q = r.qty.toDouble();
    if (!q.isFinite) throw CalcError('Enter the quantity returned for $label.');
    final qMilli = _milli(q);
    if (qMilli <= 0) throw CalcError('Enter the quantity returned for $label.');
    if ((q * 1000 - qMilli).abs() > 1e-6) throw CalcError('Quantity for $label can have at most 3 decimals.');
    final soldMilli = _milli(l.qty);
    final doneMilli = _milli(returned['${r.line}'] ?? 0);
    if (qMilli > soldMilli - doneMilli) {
      throw CalcError('Only ${_fmt((soldMilli - doneMilli) / 1000)} ${l.unit} of $label can still be returned.');
    }
    final amount = (net[r.line] * qMilli / soldMilli).round();
    lines.add(CreditLine(
      line: r.line,
      productId: l.productId,
      code: l.code,
      name: l.name,
      unit: l.unit,
      qty: qMilli % 1000 == 0 ? qMilli ~/ 1000 : qMilli / 1000,
      ratePaise: (net[r.line] * 1000 / soldMilli).round(),
      amountPaise: amount,
    ));
  }
  lines.sort((a, b) => a.line.compareTo(b.line));
  final cap = net.fold<int>(0, (s, v) => s + v) - creditedPaise;
  var total = lines.fold<int>(0, (s, l) => s + l.amountPaise);
  if (total > cap) {
    // Rounding over several partial returns can drift by a paisa or two.
    final over = total - cap;
    final last = lines.last;
    lines[lines.length - 1] = CreditLine(
      line: last.line,
      productId: last.productId,
      code: last.code,
      name: last.name,
      unit: last.unit,
      qty: last.qty,
      ratePaise: last.ratePaise,
      amountPaise: (last.amountPaise - over).clamp(0, last.amountPaise),
    );
    total = lines.fold<int>(0, (s, l) => s + l.amountPaise);
  }
  if (total <= 0) throw CalcError('Nothing left to credit on this invoice.');
  return (lines: lines, totalPaise: total);
}

String _fmt(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// Amount still due on an invoice after payments and credit notes.
int balanceDue(int grandTotalPaise, int paidPaise, int creditedPaise) {
  final due = grandTotalPaise - paidPaise - creditedPaise;
  return due < 0 ? 0 : due;
}
