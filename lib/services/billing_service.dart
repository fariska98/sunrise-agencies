import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../core/billing_calc.dart';
import '../core/stock_calc.dart';
import '../models/app_user.dart';
import '../models/billing.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'client_billing.dart';

/// Orders, invoices and payments.
///
/// Two billing engines, chosen by the admin in Settings (`settings/system`):
///
/// * **Server-verified** (needs the Firebase Blaze plan): every write goes
///   through a Cloud Function (functions/src), which checks permissions,
///   recomputes totals from the price list, assigns the bill number and updates
///   the shop balance in one transaction. Firestore rules then make billing
///   read-only for the app.
/// * **Test mode** (free Spark plan, the default): the same logic runs in the
///   app ([ClientBilling]) and the rules allow those writes.
///
/// Salesmen's queries are always filtered to their own documents, matching the
/// Firestore rules.
class BillingService {
  BillingService(this._db, this._fns, this._audit, this._currentUser);
  final FirebaseFirestore _db;
  final FirebaseFunctions _fns;
  final AuditService _audit;
  final AppUser? Function() _currentUser;
  late final ClientBilling _client = ClientBilling(_db, _audit);

  /// How many recent documents the list screens keep live.
  static const recentLimit = 500;

  CollectionReference<Map<String, dynamic>> get _orders => _db.collection('orders');
  CollectionReference<Map<String, dynamic>> get _invoices => _db.collection('invoices');
  CollectionReference<Map<String, dynamic>> get _payments => _db.collection('payments');
  CollectionReference<Map<String, dynamic>> get _credits => _db.collection('credit_notes');
  DocumentReference<Map<String, dynamic>> get _settings => _db.doc('settings/company');

  // ------------------------------------------------------------ reads

  Query<Map<String, dynamic>> _own(Query<Map<String, dynamic>> q, AppUser u, String field) =>
      u.isAdmin ? q : q.where(field, isEqualTo: u.uid);

  Stream<List<SalesOrder>> watchOrders(AppUser u) => _own(_orders, u, 'salesmanId')
      .orderBy('date', descending: true)
      .limit(recentLimit)
      .snapshots()
      .map((q) => q.docs.map(SalesOrder.fromDoc).toList());

  Stream<List<Invoice>> watchInvoices(AppUser u) => _own(_invoices, u, 'salesmanId')
      .orderBy('date', descending: true)
      .limit(recentLimit)
      .snapshots()
      .map((q) => q.docs.map(Invoice.fromDoc).toList());

  /// Admin: all payments. Salesman: payments they collected.
  Stream<List<Payment>> watchPayments(AppUser u) => _own(_payments, u, 'collectedById')
      .orderBy('date', descending: true)
      .limit(recentLimit)
      .snapshots()
      .map((q) => q.docs.map(Payment.fromDoc).toList());

  /// Admin: all credit notes. Salesman: those on their invoices.
  Stream<List<CreditNote>> watchCreditNotes(AppUser u) => _own(_credits, u, 'salesmanId')
      .orderBy('date', descending: true)
      .limit(recentLimit)
      .snapshots()
      .map((q) => q.docs.map(CreditNote.fromDoc).toList());

  Stream<List<CreditNote>> creditNotesForInvoice(AppUser u, String invoiceId) =>
      _own(_credits.where('invoiceId', isEqualTo: invoiceId), u, 'salesmanId')
          .snapshots()
          .map((q) => q.docs.map(CreditNote.fromDoc).toList()..sort((a, b) => a.date.compareTo(b.date)));

  Stream<List<CreditNote>> creditNotesForCustomer(AppUser u, String customerId) =>
      _own(_credits.where('customerId', isEqualTo: customerId), u, 'salesmanId')
          .orderBy('date', descending: true)
          .snapshots()
          .map((q) => q.docs.map(CreditNote.fromDoc).toList());

  Stream<CreditNote?> watchCreditNote(String id) =>
      _credits.doc(id).snapshots().map((d) => d.exists ? CreditNote.fromDoc(d) : null);

  Stream<SalesOrder?> watchOrder(String id) =>
      _orders.doc(id).snapshots().map((d) => d.exists ? SalesOrder.fromDoc(d) : null);

  Stream<Invoice?> watchInvoice(String id) =>
      _invoices.doc(id).snapshots().map((d) => d.exists ? Invoice.fromDoc(d) : null);

  Future<Payment?> getPayment(String id) async {
    final d = await _payments.doc(id).get();
    return d.exists ? Payment.fromDoc(d) : null;
  }

  Stream<List<Payment>> paymentsForInvoice(AppUser u, String invoiceId) =>
      _own(_payments.where('invoiceId', isEqualTo: invoiceId), u, 'invoiceSalesmanId')
          .snapshots()
          .map((q) => q.docs.map(Payment.fromDoc).toList()..sort((a, b) => a.date.compareTo(b.date)));

  Stream<List<InvoiceRevision>> revisions(String invoiceId) => _invoices
      .doc(invoiceId)
      .collection('revisions')
      .snapshots()
      .map((q) => q.docs.map(InvoiceRevision.fromDoc).toList()..sort((a, b) => b.invoice.revision.compareTo(a.invoice.revision)));

  Stream<List<Invoice>> invoicesForCustomer(AppUser u, String customerId) =>
      _own(_invoices.where('customerId', isEqualTo: customerId), u, 'salesmanId')
          .orderBy('date', descending: true)
          .snapshots()
          .map((q) => q.docs.map(Invoice.fromDoc).toList());

  Stream<List<Payment>> paymentsForCustomer(AppUser u, String customerId) =>
      _own(_payments.where('customerId', isEqualTo: customerId), u, 'collectedById')
          .orderBy('date', descending: true)
          .snapshots()
          .map((q) => q.docs.map(Payment.fromDoc).toList());

  Stream<List<SalesOrder>> ordersForCustomer(AppUser u, String customerId) =>
      _own(_orders.where('customerId', isEqualTo: customerId), u, 'salesmanId')
          .orderBy('date', descending: true)
          .snapshots()
          .map((q) => q.docs.map(SalesOrder.fromDoc).toList());

  // ------------------------------------------------------------ settings

  Stream<CompanySettings> watchSettings() => _settings.snapshots().map((d) => CompanySettings.fromMap(d.data()));

  Future<void> saveSettings(AppUser actor, CompanySettings before, CompanySettings after) async {
    final (b, a) = AuditService.diff(before.toMap(), after.toMap());
    if (b.isEmpty && a.isEmpty) return;
    final batch = _db.batch()
      ..set(_settings, {...after.toMap(), 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid},
          SetOptions(merge: true));
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: 'settings.update',
        entityType: 'settings',
        entityId: 'company',
        summary: 'Updated company & billing settings',
        before: b,
        after: a,
      ),
    );
    await batch.commit();
  }

  // ------------------------------------------------------------ billing engine

  DocumentReference<Map<String, dynamic>> get _system => _db.doc('settings/system');

  /// True once the admin has switched to server-verified billing (Blaze plan).
  Stream<bool> watchServerBilling() => _system.snapshots().map((d) => d.data()?['serverBilling'] == true);

  Future<bool> _server() async => (await _system.get()).data()?['serverBilling'] == true;

  /// Whether the Cloud Functions are deployed and reachable.
  Future<bool> serverReachable() async {
    try {
      await _fns.httpsCallable('ping', options: HttpsCallableOptions(timeout: const Duration(seconds: 15))).call();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Admin: switch billing engine. Turning server billing on first checks that
  /// the Cloud Functions are deployed (they need the Blaze plan).
  Future<void> setServerBilling(AppUser actor, bool on) async {
    if (on && !await serverReachable()) {
      throw AppException(blazeRequiredMessage);
    }
    final batch = _db.batch()
      ..set(_system, {'serverBilling': on, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid},
          SetOptions(merge: true));
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: 'settings.billing_engine',
        entityType: 'settings',
        entityId: 'system',
        summary: on ? 'Switched to server-verified billing' : 'Switched billing to test mode',
        after: {'serverBilling': on},
      ),
    );
    await batch.commit();
  }

  static const blazeRequiredMessage =
      'Server-verified billing needs the Firebase Blaze (pay-as-you-go) plan. Upgrade the Firebase project, '
      'deploy the Cloud Functions, then switch again. Until then billing keeps working in test mode.';

  // ------------------------------------------------------------ writes

  Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> data) async {
    try {
      final r = await _fns.httpsCallable(name, options: HttpsCallableOptions(timeout: const Duration(seconds: 30))).call(data);
      return Map<String, dynamic>.from(r.data as Map);
    } on FirebaseFunctionsException catch (e) {
      throw AppException(switch (e.code) {
        'unavailable' || 'deadline-exceeded' => 'Could not reach the server. Check your internet connection and try again.',
        'not-found' || 'internal' when (e.message ?? '').isEmpty || e.message == 'NOT_FOUND' || e.message == 'internal' =>
          'The billing server is not reachable. $blazeRequiredMessage',
        'internal' => 'The server could not complete this. Please try again.',
        _ => e.message ?? 'Something went wrong.',
      });
    }
  }

  List<Map<String, dynamic>> _lines(List<LineInput> lines) => [for (final l in lines) l.toJson()];

  /// Creates ([id] == null) or updates an order. Returns `{id, number}`.
  Future<({String id, String number})> saveOrder({
    String? id,
    required String customerId,
    required List<LineInput> items,
    required OrderStatus status,
    RateType? rateType,
    String notes = '',
  }) async {
    if (!await _server()) {
      return _client.saveOrder(_currentUser(),
          id: id, customerId: customerId, items: items, status: status, rateType: rateType, notes: notes);
    }
    final r = await _call('saveOrder', {
      'id': ?id,
      'customerId': customerId,
      'items': _lines(items),
      'status': status.name,
      'rateType': ?rateType?.name,
      'notes': notes,
    });
    return (id: r['id'] as String, number: r['number'] as String);
  }

  Future<void> setOrderStatus(String id, OrderStatus status) async {
    if (!await _server()) return _client.setOrderStatus(_currentUser(), id, status);
    await _call('setOrderStatus', {'id': id, 'status': status.name});
  }

  Future<({String id, String number, String? receiptNumber})> createInvoice({
    String? orderId,
    required String customerId,
    required List<LineInput> items,
    RateType? rateType,
    int extraDiscountPaise = 0,
    int additionalChargesPaise = 0,
    String chargesNote = '',
    String notes = '',
    int amountReceivedPaise = 0,
    PaymentMethod paymentMethod = PaymentMethod.cash,
    String paymentReference = '',
    DateTime? date,
  }) async {
    if (!await _server()) {
      return _client.createInvoice(
        _currentUser(),
        orderId: orderId,
        customerId: customerId,
        items: items,
        rateType: rateType,
        extraDiscountPaise: extraDiscountPaise,
        additionalChargesPaise: additionalChargesPaise,
        chargesNote: chargesNote,
        notes: notes,
        amountReceivedPaise: amountReceivedPaise,
        paymentMethod: paymentMethod,
        paymentReference: paymentReference,
        date: date,
      );
    }
    final r = await _call('createInvoice', {
      'orderId': ?orderId,
      'customerId': customerId,
      'items': _lines(items),
      'rateType': ?rateType?.name,
      'extraDiscountPaise': extraDiscountPaise,
      'additionalChargesPaise': additionalChargesPaise,
      'chargesNote': chargesNote,
      'notes': notes,
      'amountReceivedPaise': amountReceivedPaise,
      'paymentMethod': paymentMethod.name,
      'paymentReference': paymentReference,
      'date': ?date?.toIso8601String(),
    });
    return (id: r['id'] as String, number: r['number'] as String, receiptNumber: r['receiptNumber'] as String?);
  }

  Future<int> updateInvoice({
    required String id,
    required List<LineInput> items,
    RateType? rateType,
    int extraDiscountPaise = 0,
    int additionalChargesPaise = 0,
    String chargesNote = '',
    String notes = '',
  }) async {
    if (!await _server()) {
      return _client.updateInvoice(
        _currentUser(),
        id: id,
        items: items,
        rateType: rateType,
        extraDiscountPaise: extraDiscountPaise,
        additionalChargesPaise: additionalChargesPaise,
        chargesNote: chargesNote,
        notes: notes,
      );
    }
    final r = await _call('updateInvoice', {
      'id': id,
      'items': _lines(items),
      'rateType': ?rateType?.name,
      'extraDiscountPaise': extraDiscountPaise,
      'additionalChargesPaise': additionalChargesPaise,
      'chargesNote': chargesNote,
      'notes': notes,
    });
    return (r['revision'] as num).toInt();
  }

  Future<void> cancelInvoice(String id, String reason) async {
    if (!await _server()) return _client.cancelInvoice(_currentUser(), id, reason);
    await _call('cancelInvoice', {'id': id, 'reason': reason});
  }

  Future<({String id, String number})> recordPayment({
    required String customerId,
    String? invoiceId,
    required int amountPaise,
    required PaymentMethod method,
    String reference = '',
    String remarks = '',
    DateTime? date,
  }) async {
    if (!await _server()) {
      return _client.recordPayment(
        _currentUser(),
        customerId: customerId,
        invoiceId: invoiceId,
        amountPaise: amountPaise,
        method: method,
        reference: reference,
        remarks: remarks,
        date: date,
      );
    }
    final r = await _call('recordPayment', {
      'customerId': customerId,
      'invoiceId': ?invoiceId,
      'amountPaise': amountPaise,
      'method': method.name,
      'reference': reference,
      'remarks': remarks,
      'date': ?date?.toIso8601String(),
    });
    return (id: r['id'] as String, number: r['number'] as String);
  }

  Future<void> voidPayment(String id, String reason) async {
    if (!await _server()) return _client.voidPayment(_currentUser(), id, reason);
    await _call('voidPayment', {'id': id, 'reason': reason});
  }

  // ------------------------------------------------------------ returns (Phase 4)

  Future<({String id, String number})> createCreditNote({
    required String invoiceId,
    required List<ReturnInput> returns,
    required String reason,
    bool restock = true,
    DateTime? date,
  }) async {
    if (!await _server()) {
      return _client.createCreditNote(_currentUser(),
          invoiceId: invoiceId, returns: returns, reason: reason, restock: restock, date: date);
    }
    final r = await _call('createCreditNote', {
      'invoiceId': invoiceId,
      'returns': [for (final x in returns) x.toJson()],
      'reason': reason,
      'restock': restock,
      'date': ?date?.toIso8601String(),
    });
    return (id: r['id'] as String, number: r['number'] as String);
  }

  Future<void> cancelCreditNote(String id, String reason) async {
    if (!await _server()) return _client.cancelCreditNote(_currentUser(), id, reason);
    await _call('cancelCreditNote', {'id': id, 'reason': reason});
  }
}
