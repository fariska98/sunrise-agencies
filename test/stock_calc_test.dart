import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/billing_calc.dart';
import 'package:sunrise/core/stock_calc.dart';

// Same cases as computeReturn in functions/test/calc.test.ts.
LineItem _line(String id, num qty, int total) => LineItem(
      productId: id,
      code: id.toUpperCase(),
      name: id,
      unit: 'Piece',
      qty: qty,
      ratePaise: 0,
      discountPercent: 0,
      grossPaise: total,
      discountPaise: 0,
      lineTotalPaise: total,
    );

void main() {
  final items = [_line('a', 3, 1000), _line('b', 2.5, 2001)];

  test('stock delta per product between two versions of a bill', () {
    final before = [_line('a', 3, 0), _line('b', 1.5, 0), _line('a', 1, 0)];
    final after = [_line('a', 4, 0), _line('c', 0.25, 0)];
    expect(stockDelta(before, after), {'b': 1.5, 'c': -0.25});
    expect(stockDelta(const [], [_line('a', 2.5, 0)]), {'a': -2.5});
  });

  test('stock level', () {
    expect(stockLevel(null, 5), StockLevel.untracked);
    expect(stockLevel(0, 5), StockLevel.out);
    expect(stockLevel(-2, 5), StockLevel.out);
    expect(stockLevel(5, 5), StockLevel.low);
    expect(stockLevel(5.5, 5), StockLevel.ok);
    expect(roundQty(10 - 0.1 - 0.2), 9.7);
  });

  test('spreads the bill discount and prices partial returns', () {
    expect(netLineValues(items, 300), [900, 1801]);
    final r = computeReturn(
      items: items,
      extraDiscountPaise: 300,
      returned: const {},
      creditedPaise: 0,
      inputs: const [ReturnInput(line: 1, qty: 1), ReturnInput(line: 0, qty: 1)],
    );
    expect([for (final l in r.lines) [l.line, l.amountPaise, l.ratePaise]], [
      [0, 300, 300],
      [1, 720, 720],
    ]);
    expect(r.totalPaise, 1020);
  });

  test('never credits more than sold or than the lines were worth', () {
    Matcher fails(String text) => throwsA(isA<CalcError>().having((e) => e.message, 'message', contains(text)));
    expect(
        () => computeReturn(
            items: items, extraDiscountPaise: 0, returned: const {'0': 2.5}, creditedPaise: 0, inputs: const [ReturnInput(line: 0, qty: 1)]),
        fails('Only 0.5 Piece'));
    expect(
        () => computeReturn(
            items: items, extraDiscountPaise: 0, returned: const {}, creditedPaise: 0, inputs: const [ReturnInput(line: 2, qty: 1)]),
        fails('not on this invoice'));
    expect(
        () => computeReturn(items: items, extraDiscountPaise: 0, returned: const {}, creditedPaise: 0, inputs: const [
              ReturnInput(line: 0, qty: 1),
              ReturnInput(line: 0, qty: 1),
            ]),
        fails('twice'));
    expect(
        () => computeReturn(
            items: items, extraDiscountPaise: 0, returned: const {}, creditedPaise: 0, inputs: const [ReturnInput(line: 0, qty: 0.0001)]),
        fails('Enter the quantity'));
    final r = computeReturn(
        items: items, extraDiscountPaise: 0, returned: const {'0': 2}, creditedPaise: 2999, inputs: const [ReturnInput(line: 0, qty: 1)]);
    expect(r.totalPaise, 2);
  });

  test('balance due after credits', () {
    expect(balanceDue(1000, 300, 200), 500);
    expect(balanceDue(1000, 900, 200), 0);
  });
}
