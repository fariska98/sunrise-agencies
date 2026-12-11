import 'package:intl/intl.dart';

import '../models/billing.dart';

// ---------------------------------------------------------------- periods

enum Period {
  today('Today'),
  yesterday('Yesterday'),
  thisWeek('This week'),
  thisMonth('This month'),
  lastMonth('Last month'),
  thisYear('This year'),
  custom('Custom');

  const Period(this.label);
  final String label;
}

/// A span of whole local days: [from] inclusive, [to] exclusive (midnight).
class DateSpan {
  const DateSpan(this.from, this.to);

  /// The single local day containing [d].
  factory DateSpan.day(DateTime d) {
    final start = DateTime(d.year, d.month, d.day);
    return DateSpan(start, DateTime(d.year, d.month, d.day + 1));
  }

  final DateTime from;
  final DateTime to;

  bool contains(DateTime d) {
    final l = d.toLocal();
    return !l.isBefore(from) && l.isBefore(to);
  }

  /// Calendar days covered.
  int get days => DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  DateTime get lastDay => DateTime(to.year, to.month, to.day - 1);

  String get label {
    final f = DateFormat('d MMM yyyy');
    return days == 1 ? f.format(from) : '${f.format(from)} – ${f.format(lastDay)}';
  }

  @override
  bool operator ==(Object other) => other is DateSpan && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// The span a preset covers on [now]. Weeks start on Monday; "this year" is the
/// Indian financial year (1 April – 31 March), matching bill numbering.
DateSpan spanFor(Period p, DateTime now, {DateSpan? custom}) {
  final today = DateTime(now.year, now.month, now.day);
  return switch (p) {
    Period.today => DateSpan.day(today),
    Period.yesterday => DateSpan.day(DateTime(today.year, today.month, today.day - 1)),
    Period.thisWeek => DateSpan(
        DateTime(today.year, today.month, today.day - (today.weekday - 1)),
        DateTime(today.year, today.month, today.day - (today.weekday - 1) + 7),
      ),
    Period.thisMonth => DateSpan(DateTime(today.year, today.month), DateTime(today.year, today.month + 1)),
    Period.lastMonth => DateSpan(DateTime(today.year, today.month - 1), DateTime(today.year, today.month)),
    Period.thisYear => () {
        final startYear = today.month >= 4 ? today.year : today.year - 1;
        return DateSpan(DateTime(startYear, 4), DateTime(startYear + 1, 4));
      }(),
    Period.custom => custom ?? DateSpan.day(today),
  };
}

// ---------------------------------------------------------------- summary

class SalesSummary {
  const SalesSummary({
    required this.invoiceCount,
    required this.salesPaise,
    required this.discountPaise,
    required this.balanceDuePaise,
    required this.collectedPaise,
    required this.paymentCount,
    required this.orderCount,
    required this.orderValuePaise,
  });

  /// Invoices that are not cancelled.
  final int invoiceCount;
  final int salesPaise;
  final int discountPaise;

  /// Still unpaid on those invoices.
  final int balanceDuePaise;

  /// Payments (not voided) received in the period, whichever bill they were for.
  final int collectedPaise;
  final int paymentCount;

  /// Orders placed (not drafts, not cancelled).
  final int orderCount;
  final int orderValuePaise;

  int get averageBillPaise => invoiceCount == 0 ? 0 : (salesPaise / invoiceCount).round();
}

Iterable<Invoice> liveInvoices(Iterable<Invoice> all) => all.where((i) => !i.cancelled);
Iterable<Payment> livePayments(Iterable<Payment> all) => all.where((p) => !p.voided);
Iterable<SalesOrder> placedOrders(Iterable<SalesOrder> all) =>
    all.where((o) => o.status != OrderStatus.draft && o.status != OrderStatus.cancelled);

SalesSummary summarize(Iterable<Invoice> invoices, Iterable<Payment> payments, Iterable<SalesOrder> orders) {
  final inv = liveInvoices(invoices).toList();
  final pay = livePayments(payments).toList();
  final ord = placedOrders(orders).toList();
  int sum<T>(List<T> l, int Function(T) f) => l.fold(0, (s, x) => s + f(x));
  return SalesSummary(
    invoiceCount: inv.length,
    salesPaise: sum(inv, (i) => i.grandTotalPaise),
    discountPaise: sum(inv, (i) => i.discountPaise),
    balanceDuePaise: sum(inv, (i) => i.balanceDuePaise),
    collectedPaise: sum(pay, (p) => p.amountPaise),
    paymentCount: pay.length,
    orderCount: ord.length,
    orderValuePaise: sum(ord, (o) => o.totalPaise),
  );
}

// ---------------------------------------------------------------- breakdowns

/// One row of a "sales by X" table.
class GroupRow {
  GroupRow(this.key, this.label, {this.sub = ''});
  final String key;
  final String label;
  String sub;
  int invoices = 0;
  int salesPaise = 0;
  int collectedPaise = 0;
  int balanceDuePaise = 0;
}

List<GroupRow> _group(
  Iterable<Invoice> invoices,
  Iterable<Payment> payments,
  String Function(Invoice) invKey,
  (String, String) Function(Invoice) invLabel,
  String Function(Payment) payKey,
  (String, String) Function(Payment) payLabel,
) {
  final rows = <String, GroupRow>{};
  for (final i in liveInvoices(invoices)) {
    final (label, sub) = invLabel(i);
    final r = rows.putIfAbsent(invKey(i), () => GroupRow(invKey(i), label, sub: sub));
    r
      ..invoices += 1
      ..salesPaise += i.grandTotalPaise
      ..balanceDuePaise += i.balanceDuePaise;
  }
  for (final p in livePayments(payments)) {
    final (label, sub) = payLabel(p);
    rows.putIfAbsent(payKey(p), () => GroupRow(payKey(p), label, sub: sub)).collectedPaise += p.amountPaise;
  }
  return rows.values.toList()
    ..sort((a, b) {
      final c = b.salesPaise.compareTo(a.salesPaise);
      return c != 0 ? c : b.collectedPaise.compareTo(a.collectedPaise);
    });
}

/// Sales by the salesman who billed; collections by who collected.
List<GroupRow> bySalesman(Iterable<Invoice> invoices, Iterable<Payment> payments) => _group(
      invoices,
      payments,
      (i) => i.salesmanId,
      (i) => (i.salesmanName.isEmpty ? 'Unknown' : i.salesmanName, ''),
      (p) => p.collectedById,
      (p) => (p.collectedByName.isEmpty ? 'Unknown' : p.collectedByName, ''),
    );

List<GroupRow> byShop(Iterable<Invoice> invoices, Iterable<Payment> payments) => _group(
      invoices,
      payments,
      (i) => i.customerId,
      (i) => (i.customer.name, [i.customer.code, i.customer.place].where((s) => s.isNotEmpty).join(' · ')),
      (p) => p.customerId,
      (p) => (p.customerName, [p.customerCode, p.customerPlace].where((s) => s.isNotEmpty).join(' · ')),
    );

class ProductRow {
  ProductRow(this.productId, this.code, this.name, this.unit);
  final String productId;
  final String code;
  final String name;
  final String unit;
  num qty = 0;
  int valuePaise = 0;
  int invoices = 0;
}

/// Quantity and value sold per product (line totals, before any bill discount).
List<ProductRow> byProduct(Iterable<Invoice> invoices) {
  final rows = <String, ProductRow>{};
  for (final i in liveInvoices(invoices)) {
    final seen = <String>{};
    for (final l in i.items) {
      final r = rows.putIfAbsent(l.productId, () => ProductRow(l.productId, l.code, l.name, l.unit));
      r
        ..qty += l.qty
        ..valuePaise += l.lineTotalPaise;
      if (seen.add(l.productId)) r.invoices += 1;
    }
  }
  return rows.values.toList()..sort((a, b) => b.valuePaise.compareTo(a.valuePaise));
}

/// Amount collected per payment method, in enum order, methods with nothing left out.
List<(PaymentMethod, int, int)> byMethod(Iterable<Payment> payments) {
  final amount = <PaymentMethod, int>{};
  final count = <PaymentMethod, int>{};
  for (final p in livePayments(payments)) {
    amount[p.method] = (amount[p.method] ?? 0) + p.amountPaise;
    count[p.method] = (count[p.method] ?? 0) + 1;
  }
  return [
    for (final m in PaymentMethod.values)
      if (amount.containsKey(m)) (m, count[m]!, amount[m]!),
  ];
}

// ---------------------------------------------------------------- trend

class TrendPoint {
  TrendPoint(this.start, this.label, this.longLabel);
  final DateTime start;
  final String label;
  final String longLabel;
  int salesPaise = 0;
  int invoices = 0;
  int collectedPaise = 0;
}

/// Sales per day for spans up to two months, otherwise per month. Every bucket
/// in the span is present, so gaps show as zero rather than disappearing.
List<TrendPoint> trend(DateSpan span, Iterable<Invoice> invoices, Iterable<Payment> payments) {
  final daily = span.days <= 62;
  final points = <TrendPoint>[];
  final index = <DateTime, TrendPoint>{};
  DateTime keyOf(DateTime d) {
    final l = d.toLocal();
    return daily ? DateTime(l.year, l.month, l.day) : DateTime(l.year, l.month);
  }

  for (var d = daily ? span.from : DateTime(span.from.year, span.from.month);
      d.isBefore(span.to);
      d = daily ? DateTime(d.year, d.month, d.day + 1) : DateTime(d.year, d.month + 1)) {
    final p = daily
        ? TrendPoint(d, DateFormat('d').format(d), DateFormat('EEE, d MMM').format(d))
        : TrendPoint(d, DateFormat('MMM').format(d), DateFormat('MMMM yyyy').format(d));
    points.add(p);
    index[d] = p;
  }
  for (final i in liveInvoices(invoices)) {
    final p = index[keyOf(i.date)];
    if (p == null) continue;
    p
      ..salesPaise += i.grandTotalPaise
      ..invoices += 1;
  }
  for (final pay in livePayments(payments)) {
    index[keyOf(pay.date)]?.collectedPaise += pay.amountPaise;
  }
  return points;
}

// ---------------------------------------------------------------- ledger

enum LedgerKind { opening, invoice, payment, credit }

class LedgerEntry {
  const LedgerEntry({
    required this.date,
    required this.kind,
    required this.reference,
    required this.particulars,
    required this.debitPaise,
    required this.creditPaise,
    required this.balancePaise,
    this.id,
  });
  final DateTime? date;
  final LedgerKind kind;
  final String reference;
  final String particulars;
  final int debitPaise;
  final int creditPaise;

  /// Running balance after this entry (positive = the shop owes us).
  final int balancePaise;

  /// Invoice or payment id, for opening it.
  final String? id;
}

class Ledger {
  const Ledger(this.entries, {required this.openingPaise, required this.closingPaise, required this.debitPaise, required this.creditPaise});
  final List<LedgerEntry> entries;

  /// Balance at the start of the period (the shop's opening balance plus
  /// everything before the period).
  final int openingPaise;
  final int closingPaise;
  final int debitPaise;
  final int creditPaise;
}

/// A shop's account: invoices debit it, payments credit it. Cancelled invoices
/// and voided payments are left out, exactly as they are from the balance.
/// With [span], earlier activity is folded into the opening balance and later
/// activity is ignored.
Ledger buildLedger({
  required int openingBalancePaise,
  required Iterable<Invoice> invoices,
  required Iterable<Payment> payments,
  Iterable<CreditNote> creditNotes = const [],
  DateSpan? span,
}) {
  final events = <(DateTime, int, LedgerEntry Function(int balance))>[
    for (final i in liveInvoices(invoices))
      (
        i.date,
        0,
        (b) => LedgerEntry(
              date: i.date,
              kind: LedgerKind.invoice,
              reference: i.number,
              particulars: 'Invoice${i.salesmanName.isEmpty ? '' : ' · ${i.salesmanName}'}',
              debitPaise: i.grandTotalPaise,
              creditPaise: 0,
              balancePaise: b,
              id: i.id,
            ),
      ),
    for (final p in livePayments(payments))
      (
        p.date,
        1,
        (b) => LedgerEntry(
              date: p.date,
              kind: LedgerKind.payment,
              reference: p.number,
              particulars: 'Payment · ${p.method.label}'
                  '${p.invoiceNumber == null ? ' · on account' : ' · for ${p.invoiceNumber}'}'
                  '${p.reference.isEmpty ? '' : ' · ${p.reference}'}',
              debitPaise: 0,
              creditPaise: p.amountPaise,
              balancePaise: b,
              id: p.id,
            ),
      ),
    for (final n in creditNotes.where((n) => !n.cancelled))
      (
        n.date,
        2,
        (b) => LedgerEntry(
              date: n.date,
              kind: LedgerKind.credit,
              reference: n.number,
              particulars: 'Credit note · return against ${n.invoiceNumber}${n.reason.isEmpty ? '' : ' · ${n.reason}'}',
              debitPaise: 0,
              creditPaise: n.totalPaise,
              balancePaise: b,
              id: n.id,
            ),
      ),
  ]..sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });

  var balance = openingBalancePaise;
  var opening = openingBalancePaise;
  var debit = 0, credit = 0;
  final entries = <LedgerEntry>[];
  var openingAdded = false;
  void addOpening() {
    if (openingAdded) return;
    openingAdded = true;
    opening = balance;
    entries.add(LedgerEntry(
      date: span?.from,
      kind: LedgerKind.opening,
      reference: '',
      particulars: span == null ? 'Opening balance' : 'Balance brought forward',
      debitPaise: 0,
      creditPaise: 0,
      balancePaise: balance,
    ));
  }

  for (final (date, _, make) in events) {
    final local = date.toLocal();
    if (span != null && local.isBefore(span.from)) {
      final e = make(0);
      balance += e.debitPaise - e.creditPaise;
      continue;
    }
    if (span != null && !local.isBefore(span.to)) break;
    addOpening();
    final probe = make(0);
    balance += probe.debitPaise - probe.creditPaise;
    debit += probe.debitPaise;
    credit += probe.creditPaise;
    entries.add(make(balance));
  }
  addOpening();
  return Ledger(entries, openingPaise: opening, closingPaise: balance, debitPaise: debit, creditPaise: credit);
}
