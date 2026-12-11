import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/reports.dart';
import '../models/app_user.dart';
import '../models/billing.dart';

/// Invoices, payments and orders dated within one span.
class ReportData {
  const ReportData(this.span, this.invoices, this.payments, this.orders, [this.creditNotes = const []]);
  final DateSpan span;
  final List<Invoice> invoices;
  final List<Payment> payments;
  final List<SalesOrder> orders;

  /// Returns (credit notes) dated in the span.
  final List<CreditNote> creditNotes;

  int get returnsPaise => creditNotes.where((n) => !n.cancelled).fold(0, (s, n) => s + n.totalPaise);
}

/// Read-only queries behind dashboards, Daily Sales, Reports and the ledger.
///
/// Scoping matches the security rules: an admin sees everything, a salesman
/// only the bills they made and the payments they collected.
class ReportService {
  ReportService(this._db);
  final FirebaseFirestore _db;

  Query<Map<String, dynamic>> _ranged(String collection, String ownerField, AppUser u, DateSpan s) {
    Query<Map<String, dynamic>> q = _db.collection(collection);
    if (!u.isAdmin) q = q.where(ownerField, isEqualTo: u.uid);
    return q
        .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(s.from))
        .where('date', isLessThan: Timestamp.fromDate(s.to))
        .orderBy('date', descending: true);
  }

  Stream<List<Invoice>> invoices(AppUser u, DateSpan s) =>
      _ranged('invoices', 'salesmanId', u, s).snapshots().map((q) => q.docs.map(Invoice.fromDoc).toList());

  Stream<List<Payment>> payments(AppUser u, DateSpan s) =>
      _ranged('payments', 'collectedById', u, s).snapshots().map((q) => q.docs.map(Payment.fromDoc).toList());

  Stream<List<SalesOrder>> orders(AppUser u, DateSpan s) =>
      _ranged('orders', 'salesmanId', u, s).snapshots().map((q) => q.docs.map(SalesOrder.fromDoc).toList());

  /// Live invoices, payments and orders for [s]; emits once all three have loaded.
  Stream<List<CreditNote>> creditNotes(AppUser u, DateSpan s) =>
      _ranged('credit_notes', 'salesmanId', u, s).snapshots().map((q) => q.docs.map(CreditNote.fromDoc).toList());

  /// Live invoices, payments, orders and returns for [s]; emits once all have loaded.
  Stream<ReportData> watch(AppUser u, DateSpan s) => combineLatest3(
        invoices(u, s),
        payments(u, s),
        combineLatest2(orders(u, s), creditNotes(u, s), (List<SalesOrder> o, List<CreditNote> n) => (o, n)),
        (List<Invoice> i, List<Payment> p, (List<SalesOrder>, List<CreditNote>) on) => ReportData(s, i, p, on.$1, on.$2),
      );

  /// Admin: every invoice still waiting for money, oldest first.
  Stream<List<Invoice>> unpaidInvoices() => _db
      .collection('invoices')
      .where('paymentStatus', whereIn: [PaymentStatus.unpaid.name, PaymentStatus.partial.name])
      .snapshots()
      .map((q) => q.docs.map(Invoice.fromDoc).where((i) => !i.cancelled && i.balanceDuePaise > 0).toList()
        ..sort((a, b) => a.date.compareTo(b.date)));
}

/// Emits [combine] of the latest value of each stream once all have emitted.
Stream<R> combineLatest3<A, B, C, R>(Stream<A> a, Stream<B> b, Stream<C> c, R Function(A, B, C) combine) {
  late final StreamController<R> out;
  final subs = <StreamSubscription<Object?>>[];
  A? va;
  B? vb;
  C? vc;
  var ha = false, hb = false, hc = false;
  void emit() {
    if (ha && hb && hc) out.add(combine(va as A, vb as B, vc as C));
  }

  out = StreamController<R>(
    onListen: () {
      subs
        ..add(a.listen((v) {
          va = v;
          ha = true;
          emit();
        }, onError: out.addError))
        ..add(b.listen((v) {
          vb = v;
          hb = true;
          emit();
        }, onError: out.addError))
        ..add(c.listen((v) {
          vc = v;
          hc = true;
          emit();
        }, onError: out.addError));
    },
    onCancel: () => Future.wait(subs.map((s) => s.cancel())),
  );
  return out.stream;
}

/// Two-stream version of [combineLatest3].
Stream<R> combineLatest2<A, B, R>(Stream<A> a, Stream<B> b, R Function(A, B) combine) =>
    combineLatest3<A, B, bool, R>(a, b, Stream.value(true), (x, y, _) => combine(x, y));
