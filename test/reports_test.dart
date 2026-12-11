import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/reports.dart';
import 'package:sunrise/models/billing.dart';

Invoice _inv(String id, DateTime date, int total, {int paid = 0, bool cancelled = false, String salesman = 's1', String shop = 'c1', List<Map<String, dynamic>>? items}) =>
    Invoice.fromMap(id, {
      'number': 'INV/$id',
      'date': date,
      'customerId': shop,
      'customer': {'name': 'Shop $shop', 'code': shop.toUpperCase(), 'place': 'Kochi'},
      'salesmanId': salesman,
      'salesmanName': 'Salesman $salesman',
      'grandTotalPaise': total,
      'amountPaidPaise': paid,
      'balanceDuePaise': total - paid,
      'paymentStatus': paid == 0 ? 'unpaid' : (paid >= total ? 'paid' : 'partial'),
      'status': cancelled ? 'cancelled' : 'active',
      'items': items ?? const [],
    });

Payment _pay(String id, DateTime date, int amount, {bool voided = false, String by = 's1', String shop = 'c1', PaymentMethod method = PaymentMethod.cash}) => Payment(
      id: id,
      number: 'RCT/$id',
      date: date,
      customerId: shop,
      customerName: 'Shop $shop',
      customerCode: shop.toUpperCase(),
      customerPlace: 'Kochi',
      amountPaise: amount,
      method: method,
      collectedById: by,
      collectedByName: 'Salesman $by',
      voided: voided,
    );

Map<String, dynamic> _line(String id, num qty, int total) =>
    {'productId': id, 'code': id.toUpperCase(), 'name': 'Product $id', 'unit': 'Piece', 'qty': qty, 'lineTotalPaise': total};

void main() {
  group('periods', () {
    final wed = DateTime(2026, 12, 9, 15, 30); // a Wednesday

    test('today, yesterday and the Monday-based week', () {
      expect(spanFor(Period.today, wed), DateSpan(DateTime(2026, 12, 9), DateTime(2026, 12, 10)));
      expect(spanFor(Period.yesterday, wed), DateSpan(DateTime(2026, 12, 8), DateTime(2026, 12, 9)));
      expect(spanFor(Period.thisWeek, wed), DateSpan(DateTime(2026, 12, 7), DateTime(2026, 12, 14)));
      expect(spanFor(Period.thisWeek, wed).days, 7);
    });

    test('months roll over the year end', () {
      final jan = DateTime(2027, 1, 15);
      expect(spanFor(Period.thisMonth, jan), DateSpan(DateTime(2027, 1, 1), DateTime(2027, 2, 1)));
      expect(spanFor(Period.lastMonth, jan), DateSpan(DateTime(2026, 12, 1), DateTime(2027, 1, 1)));
    });

    test('this year is the April–March financial year', () {
      expect(spanFor(Period.thisYear, wed), DateSpan(DateTime(2026, 4, 1), DateTime(2027, 4, 1)));
      expect(spanFor(Period.thisYear, DateTime(2027, 3, 31)), DateSpan(DateTime(2026, 4, 1), DateTime(2027, 4, 1)));
      expect(spanFor(Period.thisYear, DateTime(2027, 4, 1)), DateSpan(DateTime(2027, 4, 1), DateTime(2028, 4, 1)));
    });

    test('a span includes its first day and excludes the next', () {
      final s = DateSpan.day(DateTime(2026, 12, 9));
      expect(s.contains(DateTime(2026, 12, 9)), isTrue);
      expect(s.contains(DateTime(2026, 12, 9, 23, 59)), isTrue);
      expect(s.contains(DateTime(2026, 12, 10)), isFalse);
    });
  });

  group('summary and breakdowns', () {
    final d = DateTime(2026, 12, 9, 10);
    final invoices = [
      _inv('1', d, 10000, paid: 10000, items: [_line('a', 2, 6000), _line('b', 1, 4000)]),
      _inv('2', d, 5000, paid: 2000, salesman: 's2', shop: 'c2', items: [_line('a', 1, 3000), _line('a', 1, 2000)]),
      _inv('3', d, 99999, cancelled: true, items: [_line('b', 9, 99999)]),
    ];
    final payments = [
      _pay('1', d, 10000),
      _pay('2', d, 2000, by: 's2', shop: 'c2', method: PaymentMethod.upi),
      _pay('3', d, 777, voided: true),
    ];

    test('cancelled invoices and voided payments never count', () {
      final s = summarize(invoices, payments, const []);
      expect(s.invoiceCount, 2);
      expect(s.salesPaise, 15000);
      expect(s.balanceDuePaise, 3000);
      expect(s.collectedPaise, 12000);
      expect(s.paymentCount, 2);
      expect(s.averageBillPaise, 7500);
    });

    test('salesman and shop tables, best first', () {
      final men = bySalesman(invoices, payments);
      expect(men.map((r) => (r.key, r.salesPaise, r.collectedPaise, r.invoices)), [('s1', 10000, 10000, 1), ('s2', 5000, 2000, 1)]);
      final shops = byShop(invoices, payments);
      expect(shops.first.key, 'c1');
      expect(shops.last.balanceDuePaise, 3000);
    });

    test('products add up quantity and count each invoice once', () {
      final rows = byProduct(invoices);
      expect(rows.first.productId, 'a');
      expect(rows.first.qty, 4);
      expect(rows.first.valuePaise, 11000);
      expect(rows.first.invoices, 2);
      expect(rows.last.valuePaise, 4000, reason: 'the cancelled invoice is left out');
    });

    test('collections by method', () {
      expect(byMethod(payments), [(PaymentMethod.cash, 1, 10000), (PaymentMethod.upi, 1, 2000)]);
    });
  });

  group('trend', () {
    test('a month has one bucket per day, gaps included', () {
      final span = spanFor(Period.thisMonth, DateTime(2026, 12, 9));
      final pts = trend(span, [_inv('1', DateTime(2026, 12, 3, 9), 500), _inv('2', DateTime(2026, 12, 3, 18), 700)],
          [_pay('1', DateTime(2026, 12, 4), 300)]);
      expect(pts, hasLength(31));
      expect(pts[2].salesPaise, 1200);
      expect(pts[2].invoices, 2);
      expect(pts[3].collectedPaise, 300);
      expect(pts[10].salesPaise, 0);
    });

    test('a year is bucketed by month', () {
      final span = spanFor(Period.thisYear, DateTime(2026, 12, 9));
      final pts = trend(span, [_inv('1', DateTime(2027, 2, 10), 900)], const []);
      expect(pts, hasLength(12));
      expect(pts.first.label, 'Apr');
      expect(pts[10].salesPaise, 900);
    });
  });

  group('ledger', () {
    final invoices = [
      _inv('1', DateTime(2026, 11, 20), 50000),
      _inv('2', DateTime(2026, 12, 5), 30000),
      _inv('3', DateTime(2026, 12, 6), 99999, cancelled: true),
    ];
    final payments = [
      _pay('1', DateTime(2026, 11, 25), 20000),
      _pay('2', DateTime(2026, 12, 5, 18), 10000),
      _pay('3', DateTime(2026, 12, 7), 5555, voided: true),
    ];

    test('all time: opening balance, running balance, closing = what the shop owes', () {
      final l = buildLedger(openingBalancePaise: 250000, invoices: invoices, payments: payments);
      expect(l.entries.map((e) => e.kind),
          [LedgerKind.opening, LedgerKind.invoice, LedgerKind.payment, LedgerKind.invoice, LedgerKind.payment]);
      expect(l.entries.map((e) => e.balancePaise), [250000, 300000, 280000, 310000, 300000]);
      expect(l.closingPaise, 250000 + 80000 - 30000);
      expect(l.debitPaise, 80000);
      expect(l.creditPaise, 30000);
    });

    test('a period brings earlier activity forward and ignores later activity', () {
      final l = buildLedger(
        openingBalancePaise: 250000,
        invoices: invoices,
        payments: payments,
        span: DateSpan(DateTime(2026, 12, 1), DateTime(2026, 12, 5, 12)),
      );
      expect(l.openingPaise, 280000);
      expect(l.entries.first.particulars, 'Balance brought forward');
      expect(l.entries, hasLength(2), reason: 'the evening payment on the 5th is after the span');
      expect(l.closingPaise, 310000);
    });

    test('a shop with no activity just shows its opening balance', () {
      final l = buildLedger(openingBalancePaise: -5000, invoices: const [], payments: const []);
      expect(l.entries.single.kind, LedgerKind.opening);
      expect(l.closingPaise, -5000);
    });
  });
}
