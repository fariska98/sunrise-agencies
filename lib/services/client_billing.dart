import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/billing_calc.dart';
import '../core/stock_calc.dart';
import '../models/app_user.dart';
import '../models/billing.dart';
import '../models/customer.dart';
import '../models/inventory.dart';
import '../models/product.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'inventory_service.dart';

/// Test-mode billing: the same operations as the Cloud Functions in
/// functions/src (orders.ts, invoices.ts, payments.ts), run from the app in
/// Firestore transactions. Used while the project is on the free Spark plan,
/// where Cloud Functions can't be deployed. Keep the two in step.
///
/// Once the Blaze plan is enabled and the functions are deployed, the admin
/// switches to server-verified billing in Settings; the Firestore rules then
/// refuse these client writes.
class ClientBilling {
  ClientBilling(this._db, this._audit);
  final FirebaseFirestore _db;
  final AuditService _audit;

  static const _invoiceableOrder = ['draft', 'pending', 'confirmed', 'processing'];

  // ------------------------------------------------------------ helpers

  Never _fail(String message) => throw AppException(message);

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on CalcError catch (e) {
      throw AppException(e.message);
    }
  }

  AppUser _actor(AppUser? u) {
    if (u == null || !u.active) _fail('Please sign in again.');
    return u;
  }

  Future<CompanySettings> _settings() async =>
      CompanySettings.fromMap((await _db.doc('settings/company').get()).data());

  Future<SystemSettings> _system() async => SystemSettings.fromMap((await _db.doc('settings/system').get()).data());

  // ------------------------------------------------------------ stock

  /// Reads the products whose stock may change. Call before any write in [tx].
  Future<Map<String, Map<String, dynamic>>> _stockRead(Transaction tx, Iterable<String> ids) async {
    final out = <String, Map<String, dynamic>>{};
    for (final id in {...ids}) {
      final s = await tx.get(_db.doc('products/$id'));
      if (s.exists) out[id] = s.data()!;
    }
    return out;
  }

  /// Moves stock of tracked products by [change] (+ in, − out) and records
  /// each movement. Untracked products (no stock figure) are skipped.
  /// Returns the change applied per product.
  Map<String, double> _stockWrite(
    Transaction tx,
    AppUser actor,
    Map<String, Map<String, dynamic>> products,
    Map<String, num> change,
    StockMoveType type, {
    required String refType,
    required String refId,
    required String refNumber,
    DateTime? date,
  }) {
    final applied = <String, double>{};
    for (final e in change.entries) {
      final p = products[e.key];
      final current = p?['stockQty'] as num?;
      final q = roundQty(e.value);
      if (p == null || current == null || q == 0) continue;
      final next = roundQty(current + q);
      tx.update(_db.doc('products/${e.key}'), {'stockQty': next, 'stockUpdatedAt': FieldValue.serverTimestamp()});
      tx.set(
          _db.collection('stock_moves').doc(),
          stockMoveData(
              actor: actor,
              productId: e.key,
              product: p,
              type: type,
              qty: q,
              balanceAfter: next,
              date: date,
              refType: refType,
              refId: refId,
              refNumber: refNumber));
      applied[e.key] = q;
    }
    return applied;
  }

  static Map<String, num> _stockOutOf(Map<String, dynamic> invoice) => {
        for (final e in (invoice['stockOut'] as Map? ?? const {}).entries)
          if (e.value is num) '${e.key}': e.value as num,
      };

  Future<(DocumentReference<Map<String, dynamic>>, Customer)> _customer(String id, {bool mustBeActive = true}) async {
    if (id.isEmpty) _fail('Select a shop.');
    final snap = await _db.doc('customers/$id').get();
    if (!snap.exists) _fail('Shop not found.');
    final c = Customer.fromDoc(snap);
    if (mustBeActive && !c.active) _fail('${c.shopName} is inactive.');
    return (snap.reference, c);
  }

  Future<Map<String, PricedProduct>> _products(Iterable<String> ids) async {
    final snaps = await Future.wait({...ids}.map((id) => _db.doc('products/$id').get()));
    return {
      for (final s in snaps)
        if (s.exists) s.id: _priced(Product.fromDoc(s)) else s.id: _fail('A product on this bill no longer exists.'),
    };
  }

  PricedProduct _priced(Product p) => PricedProduct(
        id: p.id,
        code: p.code,
        name: p.name,
        unit: p.unit,
        sellingRatePaise: p.sellingRate,
        wholesaleRatePaise: p.wholesaleRate,
        minSellingRatePaise: p.minSellingRate,
        active: p.active,
      );

  Future<List<LineItem>> _price(AppUser actor, CompanySettings settings, List<LineInput> inputs, RateType rt, Set<String> allowInactive) async {
    if (inputs.isEmpty) _fail('Add at least one product.');
    if (inputs.length > BillLimits.maxLines) _fail('At most ${BillLimits.maxLines} lines.');
    final products = await _products(inputs.map((i) => i.productId));
    final rules = PricingRules(
      isAdmin: actor.isAdmin,
      maxDiscountPercent: settings.salesmanMaxDiscountPercent,
      allowInactive: allowInactive,
    );
    return [for (final i in inputs) computeLine(products[i.productId]!, i, rt, rules)];
  }

  /// Reads the per-financial-year counter. Call before any write in [tx].
  Future<({String fy, String number, void Function() commit})> _next(
      Transaction tx, String kind, String prefix, DateTime date) async {
    final fy = financialYear(date);
    final ref = _db.doc('counters/$kind-$fy');
    final next = ((await tx.get(ref)).data()?['next'] as num?)?.toInt() ?? 1;
    return (fy: fy, number: documentNumber(prefix, fy, next), commit: () => tx.set(ref, {'next': next + 1}));
  }

  void _log(Transaction tx, AppUser actor, String action, String type, String id, String summary,
          [Map<String, dynamic>? before, Map<String, dynamic>? after]) =>
      _audit.addToTransaction(
          tx,
          _audit.entry(
              actor: actor, action: action, entityType: type, entityId: id, summary: summary, before: before, after: after));

  DateTime _date(AppUser actor, DateTime? d) {
    if (!actor.isAdmin || d == null) return DateTime.now();
    if (d.isAfter(DateTime.now().add(const Duration(days: 1)))) _fail('Date cannot be in the future.');
    return d;
  }

  Map<String, dynamic> _snapshot(String id, Customer c) => {
        'id': id,
        'code': c.code,
        'name': c.shopName,
        'owner': c.ownerName,
        'phone': c.phone,
        'address': c.address,
        'place': c.place,
      };

  String _str(String s, int max) => s.trim().length > max ? s.trim().substring(0, max) : s.trim();

  RateType _rateType(AppUser actor, RateType? requested, RateType fallback) =>
      actor.isAdmin && requested != null ? requested : fallback;

  List<Map<String, dynamic>> _maps(List<LineItem> items) => [for (final l in items) l.toMap()];

  // ------------------------------------------------------------ orders

  Future<({String id, String number})> saveOrder(
    AppUser? user, {
    String? id,
    required String customerId,
    required List<LineInput> items,
    required OrderStatus status,
    RateType? rateType,
    String notes = '',
  }) =>
      _guard(() async {
        final actor = _actor(user);
        final allowed = actor.isAdmin
            ? [OrderStatus.draft, OrderStatus.pending, OrderStatus.confirmed]
            : [OrderStatus.draft, OrderStatus.pending];
        if (!allowed.contains(status)) _fail('Cannot save an order as ${status.label.toLowerCase()}.');
        final settings = await _settings();
        final (cRef, customer) = await _customer(customerId);
        final rt = _rateType(actor, rateType, customer.priceLevel);
        final ref = id == null ? _db.collection('orders').doc() : _db.doc('orders/$id');
        var existing = <String>{};
        if (id != null) {
          final prev = await ref.get();
          if (!prev.exists) _fail('Order not found.');
          existing = {for (final l in SalesOrder.fromDoc(prev).items) l.productId};
        }
        final lines = await _price(actor, settings, items, rt, existing);
        final totals = totalsOf(lines);
        final body = {
          'customerId': cRef.id,
          'customer': _snapshot(cRef.id, customer),
          'rateType': rt.name,
          'items': _maps(lines),
          'subtotalPaise': totals.subtotalPaise,
          'discountPaise': totals.discountPaise,
          'totalPaise': totals.grandTotalPaise,
          'notes': _str(notes, 1000),
          'status': status.name,
        };

        return _db.runTransaction((tx) async {
          if (id == null) {
            final now = DateTime.now();
            final n = await _next(tx, 'order', settings.orderPrefix, now);
            n.commit();
            tx.set(ref, {
              ...body,
              'number': n.number,
              'fy': n.fy,
              'date': Timestamp.fromDate(now),
              'salesmanId': actor.uid,
              'salesmanName': actor.name,
              'invoiceId': null,
              'createdAt': FieldValue.serverTimestamp(),
              'updatedAt': FieldValue.serverTimestamp(),
            });
            _log(tx, actor, 'order.create', 'order', ref.id, 'Created order ${n.number} for ${customer.shopName}', null,
                {'total': totals.grandTotalPaise, 'items': lines.length, 'status': status.name});
            return (id: ref.id, number: n.number);
          }
          final snap = await tx.get(ref);
          final prev = SalesOrder.fromDoc(snap);
          if (!actor.isAdmin && prev.salesmanId != actor.uid) _fail('You can only edit your own orders.');
          final editable = actor.isAdmin
              ? [OrderStatus.draft, OrderStatus.pending, OrderStatus.confirmed]
              : [OrderStatus.draft, OrderStatus.pending];
          if (!editable.contains(prev.status)) _fail('A ${prev.status.label.toLowerCase()} order can no longer be edited.');
          tx.update(ref, {...body, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid});
          _log(tx, actor, 'order.update', 'order', ref.id, 'Edited order ${prev.number}',
              {'total': prev.totalPaise, 'items': prev.items.length, 'status': prev.status.name, 'customerId': prev.customerId},
              {'total': totals.grandTotalPaise, 'items': lines.length, 'status': status.name, 'customerId': cRef.id});
          return (id: ref.id, number: prev.number);
        });
      });

  Future<void> setOrderStatus(AppUser? user, String id, OrderStatus status) => _guard(() async {
        final actor = _actor(user);
        if (status == OrderStatus.completed) _fail('Invalid status change.');
        final ref = _db.doc('orders/$id');
        await _db.runTransaction((tx) async {
          final snap = await tx.get(ref);
          if (!snap.exists) _fail('Order not found.');
          final o = SalesOrder.fromDoc(snap);
          if (!o.status.isOpen) _fail('This order is already ${o.status.label.toLowerCase()}.');
          if (!actor.isAdmin) {
            final ok = o.salesmanId == actor.uid &&
                ((o.status == OrderStatus.draft && status == OrderStatus.pending) ||
                    ([OrderStatus.draft, OrderStatus.pending].contains(o.status) && status == OrderStatus.cancelled));
            if (!ok) _fail('You cannot make this change.');
          }
          tx.update(ref, {'status': status.name, 'updatedAt': FieldValue.serverTimestamp(), 'updatedBy': actor.uid});
          _log(tx, actor, status == OrderStatus.cancelled ? 'order.cancel' : 'order.status', 'order', id,
              'Order ${o.number}: ${o.status.name} → ${status.name}', {'status': o.status.name}, {'status': status.name});
        });
      });

  // ------------------------------------------------------------ invoices

  Future<({String id, String number, String? receiptNumber})> createInvoice(
    AppUser? user, {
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
  }) =>
      _guard(() async {
        final actor = _actor(user);
        final settings = await _settings();
        final (cRef, customer) = await _customer(customerId);
        final rt = _rateType(actor, rateType, customer.priceLevel);
        if (extraDiscountPaise > 0 && !actor.isAdmin) _fail('Only an admin can give a bill discount.');
        final system = await _system();
        final lines = await _price(actor, settings, items, rt, const {});
        final totals = totalsOf(lines, extraDiscountPaise: extraDiscountPaise, additionalChargesPaise: additionalChargesPaise);
        final received = amountReceivedPaise;
        if (received < 0) _fail('Amount received is not a valid amount.');
        if (received > totals.grandTotalPaise) _fail('Amount received is more than the bill total.');
        final when = _date(actor, date);
        final invRef = _db.collection('invoices').doc();
        final payRef = _db.collection('payments').doc();
        final snapshot = _snapshot(cRef.id, customer);

        return _db.runTransaction((tx) async {
          SalesOrder? order;
          if (orderId != null) {
            final s = await tx.get(_db.doc('orders/$orderId'));
            if (!s.exists) _fail('Order not found.');
            order = SalesOrder.fromDoc(s);
            if (!actor.isAdmin && order.salesmanId != actor.uid) _fail('Not your order.');
            if (!_invoiceableOrder.contains(order.status.name)) _fail('This order is ${order.status.label.toLowerCase()}.');
            if (order.customerId != cRef.id) _fail('Shop does not match the order.');
          }
          final inv = await _next(tx, 'invoice', settings.invoicePrefix, when);
          final rct = received > 0 ? await _next(tx, 'receipt', settings.receiptPrefix, when) : null;
          final stock = system.inventoryEnabled ? await _stockRead(tx, lines.map((l) => l.productId)) : null;

          inv.commit();
          final stockOut = stock == null
              ? null
              : _stockWrite(tx, actor, stock, {for (final e in qtyMilliByProduct(lines).entries) e.key: -e.value / 1000},
                  StockMoveType.sale,
                  refType: 'invoice', refId: invRef.id, refNumber: inv.number, date: when);
          final salesmanId = order?.salesmanId ?? actor.uid;
          final salesmanName = order?.salesmanName ?? actor.name;
          tx.set(invRef, {
            'number': inv.number,
            'fy': inv.fy,
            'date': Timestamp.fromDate(when),
            'orderId': orderId,
            'orderNumber': order?.number,
            'customerId': cRef.id,
            'customer': snapshot,
            'salesmanId': salesmanId,
            'salesmanName': salesmanName,
            'rateType': rt.name,
            'items': _maps(lines),
            ...totals.toMap(),
            'chargesNote': _str(chargesNote, 200),
            'notes': _str(notes, 1000),
            'amountPaidPaise': received,
            'balanceDuePaise': totals.grandTotalPaise - received,
            'paymentStatus': paymentStatus(totals.grandTotalPaise, received).name,
            'status': 'active',
            'revision': 1,
            if (stockOut != null) 'stockOut': {for (final e in stockOut.entries) e.key: -e.value},
            'createdBy': actor.uid,
            'createdByName': actor.name,
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
          if (rct != null) {
            rct.commit();
            tx.set(payRef, {
              'number': rct.number,
              'fy': rct.fy,
              'date': Timestamp.fromDate(when),
              'customerId': cRef.id,
              'customer': {'id': cRef.id, 'code': customer.code, 'name': customer.shopName, 'place': customer.place},
              'invoiceId': invRef.id,
              'invoiceNumber': inv.number,
              'invoiceSalesmanId': salesmanId,
              'amountPaise': received,
              'method': paymentMethod.name,
              'reference': _str(paymentReference, 100),
              'remarks': 'Received at billing',
              'collectedById': actor.uid,
              'collectedByName': actor.name,
              'status': 'active',
              'createdAt': FieldValue.serverTimestamp(),
            });
          }
          tx.update(cRef, {
            'ledgerNetPaise': FieldValue.increment(totals.grandTotalPaise - received),
            'lastInvoiceAt': Timestamp.fromDate(when),
          });
          if (orderId != null) {
            tx.update(_db.doc('orders/$orderId'), {
              'status': 'completed',
              'invoiceId': invRef.id,
              'invoiceNumber': inv.number,
              'updatedAt': FieldValue.serverTimestamp(),
              'updatedBy': actor.uid,
            });
          }
          _log(tx, actor, 'invoice.create', 'invoice', invRef.id,
              'Created invoice ${inv.number} for ${customer.shopName}${order != null ? ' from ${order.number}' : ''}', null,
              {'grandTotal': totals.grandTotalPaise, 'paid': received, 'items': lines.length});
          if (rct != null) {
            _log(tx, actor, 'payment.create', 'payment', payRef.id, 'Receipt ${rct.number} for ${inv.number}', null,
                {'amount': received, 'method': paymentMethod.name});
          }
          return (id: invRef.id, number: inv.number, receiptNumber: rct?.number);
        });
      });

  Future<int> updateInvoice(
    AppUser? user, {
    required String id,
    required List<LineInput> items,
    RateType? rateType,
    int extraDiscountPaise = 0,
    int additionalChargesPaise = 0,
    String chargesNote = '',
    String notes = '',
  }) =>
      _guard(() async {
        final actor = _actor(user);
        final ref = _db.doc('invoices/$id');
        final currentSnap = await ref.get();
        if (!currentSnap.exists) _fail('Invoice not found.');
        final current = Invoice.fromDoc(currentSnap);
        final settings = await _settings();
        final rt = _rateType(actor, rateType, current.rateType);
        if (extraDiscountPaise > 0 && !actor.isAdmin) _fail('Only an admin can give a bill discount.');
        if (current.hasReturns) _fail('This invoice has returns (credit notes), so it can no longer be edited.');
        final system = await _system();
        final lines = await _price(actor, settings, items, rt, {for (final l in current.items) l.productId});
        final totals = totalsOf(lines, extraDiscountPaise: extraDiscountPaise, additionalChargesPaise: additionalChargesPaise);

        return _db.runTransaction((tx) async {
          final snap = await tx.get(ref);
          final prevData = snap.data()!;
          final prev = Invoice.fromDoc(snap);
          if (!actor.isAdmin && prev.salesmanId != actor.uid) _fail('You can only edit your own invoices.');
          if (prev.cancelled) _fail('A cancelled invoice cannot be edited.');
          if (prev.hasReturns) _fail('This invoice has returns (credit notes), so it can no longer be edited.');
          if (totals.grandTotalPaise < prev.amountPaidPaise) {
            _fail('The new total is less than the amount already paid. Void a payment first.');
          }
          final oldOut = _stockOutOf(prevData);
          final newQty = qtyMilliByProduct(lines);
          final stock = system.inventoryEnabled ? await _stockRead(tx, {...oldOut.keys, ...newQty.keys}) : null;
          final revision = prev.revision + 1;
          tx.set(ref.collection('revisions').doc('${prev.revision}'), {
            ...prevData,
            'revisedAt': FieldValue.serverTimestamp(),
            'revisedBy': actor.uid,
            'revisedByName': actor.name,
          });
          tx.update(ref, {
            'rateType': rt.name,
            'items': _maps(lines),
            ...totals.toMap(),
            'chargesNote': _str(chargesNote, 200),
            'notes': _str(notes, 1000),
            'balanceDuePaise': totals.grandTotalPaise - prev.amountPaidPaise,
            'paymentStatus': paymentStatus(totals.grandTotalPaise, prev.amountPaidPaise).name,
            'revision': revision,
            'updatedAt': FieldValue.serverTimestamp(),
            'updatedBy': actor.uid,
            'updatedByName': actor.name,
            if (stock != null)
              'stockOut': {
                for (final e in newQty.entries)
                  if (stock[e.key]?['stockQty'] != null) e.key: e.value / 1000,
              },
          });
          if (stock != null) {
            _stockWrite(
                tx,
                actor,
                stock,
                {
                  for (final id in {...oldOut.keys, ...newQty.keys})
                    id: (oldOut[id] ?? 0) - (newQty[id] ?? 0) / 1000,
                },
                StockMoveType.saleEdit,
                refType: 'invoice',
                refId: id,
                refNumber: prev.number,
                date: prev.date);
          }
          tx.update(_db.doc('customers/${prev.customerId}'),
              {'ledgerNetPaise': FieldValue.increment(totals.grandTotalPaise - prev.grandTotalPaise)});
          _log(tx, actor, 'invoice.update', 'invoice', id, 'Edited invoice ${prev.number} (revision $revision)',
              {'grandTotal': prev.grandTotalPaise, 'discount': prev.discountPaise, 'charges': prev.additionalChargesPaise},
              {'grandTotal': totals.grandTotalPaise, 'discount': totals.discountPaise, 'charges': totals.additionalChargesPaise});
          return revision;
        });
      });

  Future<void> cancelInvoice(AppUser? user, String id, String reason) => _guard(() async {
        final actor = _actor(user);
        if (!actor.isAdmin) _fail('Only an admin can do this.');
        final why = _str(reason, 300);
        if (why.isEmpty) _fail('Enter a reason for cancelling.');
        final ref = _db.doc('invoices/$id');
        final system = await _system();
        await _db.runTransaction((tx) async {
          final snap = await tx.get(ref);
          if (!snap.exists) _fail('Invoice not found.');
          final inv = Invoice.fromDoc(snap);
          if (inv.cancelled) _fail('Invoice is already cancelled.');
          if (inv.amountPaidPaise > 0) _fail('This invoice has payments. Void them first, then cancel.');
          if (inv.hasReturns) _fail('This invoice has credit notes. Cancel them first.');
          final out = _stockOutOf(snap.data()!);
          final stock = system.inventoryEnabled && out.isNotEmpty ? await _stockRead(tx, out.keys) : null;
          if (stock != null) {
            _stockWrite(tx, actor, stock, out, StockMoveType.saleCancel,
                refType: 'invoice', refId: id, refNumber: inv.number);
          }
          tx.update(ref, {
            'status': 'cancelled',
            'cancelReason': why,
            'cancelledAt': FieldValue.serverTimestamp(),
            'cancelledBy': actor.uid,
            'cancelledByName': actor.name,
            'balanceDuePaise': 0,
            if (stock != null) 'stockOut': <String, num>{},
            'updatedAt': FieldValue.serverTimestamp(),
          });
          tx.update(_db.doc('customers/${inv.customerId}'), {'ledgerNetPaise': FieldValue.increment(-inv.grandTotalPaise)});
          if (inv.orderId != null) {
            tx.update(_db.doc('orders/${inv.orderId}'), {
              'status': 'confirmed',
              'invoiceId': null,
              'invoiceNumber': null,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
          _log(tx, actor, 'invoice.cancel', 'invoice', id, 'Cancelled invoice ${inv.number}: $why',
              {'status': 'active', 'grandTotal': inv.grandTotalPaise}, {'status': 'cancelled', 'reason': why});
        });
      });

  // ------------------------------------------------------------ payments

  Future<({String id, String number})> recordPayment(
    AppUser? user, {
    required String customerId,
    String? invoiceId,
    required int amountPaise,
    required PaymentMethod method,
    String reference = '',
    String remarks = '',
    DateTime? date,
  }) =>
      _guard(() async {
        final actor = _actor(user);
        if (amountPaise <= 0) _fail('Amount must be more than zero.');
        if (method.needsReference && reference.trim().isEmpty) _fail('Enter the cheque / transaction reference.');
        final (cRef, customer) = await _customer(customerId, mustBeActive: false);
        final settings = await _settings();
        final when = _date(actor, date);
        final payRef = _db.collection('payments').doc();

        return _db.runTransaction((tx) async {
          Invoice? inv;
          final invRef = invoiceId == null ? null : _db.doc('invoices/$invoiceId');
          if (invRef != null) {
            final s = await tx.get(invRef);
            if (!s.exists) _fail('Invoice not found.');
            inv = Invoice.fromDoc(s);
            if (inv.customerId != cRef.id) _fail('Invoice belongs to another shop.');
            if (inv.cancelled) _fail('Invoice is cancelled.');
            if (!actor.isAdmin && inv.salesmanId != actor.uid) {
              _fail('Record this as an on-account payment, or ask the admin.');
            }
            if (amountPaise > inv.balanceDuePaise) _fail('Amount is more than the invoice balance.');
          }
          final rct = await _next(tx, 'receipt', settings.receiptPrefix, when);
          rct.commit();
          tx.set(payRef, {
            'number': rct.number,
            'fy': rct.fy,
            'date': Timestamp.fromDate(when),
            'customerId': cRef.id,
            'customer': {'id': cRef.id, 'code': customer.code, 'name': customer.shopName, 'place': customer.place},
            'invoiceId': invoiceId,
            'invoiceNumber': inv?.number,
            'invoiceSalesmanId': inv?.salesmanId,
            'amountPaise': amountPaise,
            'method': method.name,
            'reference': _str(reference, 100),
            'remarks': _str(remarks, 300),
            'collectedById': actor.uid,
            'collectedByName': actor.name,
            'status': 'active',
            'createdAt': FieldValue.serverTimestamp(),
          });
          if (invRef != null && inv != null) {
            final paid = inv.amountPaidPaise + amountPaise;
            tx.update(invRef, {
              'amountPaidPaise': paid,
              'balanceDuePaise': balanceDue(inv.grandTotalPaise, paid, inv.creditedPaise),
              'paymentStatus': paymentStatus(inv.grandTotalPaise, paid + inv.creditedPaise).name,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
          tx.update(cRef, {'ledgerNetPaise': FieldValue.increment(-amountPaise), 'lastPaymentAt': Timestamp.fromDate(when)});
          _log(tx, actor, 'payment.create', 'payment', payRef.id,
              'Receipt ${rct.number}: ${customer.shopName}${inv != null ? ' against ${inv.number}' : ' (on account)'}', null,
              {'amount': amountPaise, 'method': method.name, 'invoice': inv?.number});
          return (id: payRef.id, number: rct.number);
        });
      });

  Future<void> voidPayment(AppUser? user, String id, String reason) => _guard(() async {
        final actor = _actor(user);
        if (!actor.isAdmin) _fail('Only an admin can do this.');
        final why = _str(reason, 300);
        if (why.isEmpty) _fail('Enter a reason.');
        final ref = _db.doc('payments/$id');
        await _db.runTransaction((tx) async {
          final snap = await tx.get(ref);
          if (!snap.exists) _fail('Payment not found.');
          final p = Payment.fromDoc(snap);
          if (p.voided) _fail('Payment is already void.');
          final invRef = p.invoiceId == null ? null : _db.doc('invoices/${p.invoiceId}');
          final invSnap = invRef == null ? null : await tx.get(invRef);
          tx.update(ref, {
            'status': 'void',
            'voidReason': why,
            'voidedAt': FieldValue.serverTimestamp(),
            'voidedBy': actor.uid,
            'voidedByName': actor.name,
          });
          if (invRef != null && invSnap != null && invSnap.exists) {
            final inv = Invoice.fromDoc(invSnap);
            final paid = (inv.amountPaidPaise - p.amountPaise).clamp(0, 1 << 52);
            tx.update(invRef, {
              'amountPaidPaise': paid,
              'balanceDuePaise': inv.cancelled ? 0 : balanceDue(inv.grandTotalPaise, paid, inv.creditedPaise),
              'paymentStatus': paymentStatus(inv.grandTotalPaise, paid + inv.creditedPaise).name,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
          tx.update(_db.doc('customers/${p.customerId}'), {'ledgerNetPaise': FieldValue.increment(p.amountPaise)});
          _log(tx, actor, 'payment.void', 'payment', id, 'Voided receipt ${p.number}: $why',
              {'status': 'active', 'amount': p.amountPaise}, {'status': 'void', 'reason': why});
        });
      });

  // ------------------------------------------------------------ returns / credit notes

  Future<({String id, String number})> createCreditNote(
    AppUser? user, {
    required String invoiceId,
    required List<ReturnInput> returns,
    required String reason,
    bool restock = true,
    DateTime? date,
  }) =>
      _guard(() async {
        final actor = _actor(user);
        if (!actor.isAdmin) _fail('Only an admin can record returns.');
        final why = _str(reason, 300);
        if (why.isEmpty) _fail('Enter the reason for the return.');
        final settings = await _settings();
        final system = await _system();
        final when = _date(actor, date);
        final invRef = _db.doc('invoices/$invoiceId');
        final cnRef = _db.collection('credit_notes').doc();

        return _db.runTransaction((tx) async {
          final snap = await tx.get(invRef);
          if (!snap.exists) _fail('Invoice not found.');
          final inv = Invoice.fromDoc(snap);
          if (inv.cancelled) _fail('This invoice is cancelled.');
          final r = computeReturn(
            items: inv.items,
            extraDiscountPaise: inv.extraDiscountPaise,
            returned: inv.returnedQty,
            creditedPaise: inv.creditedPaise,
            inputs: returns,
          );
          final n = await _next(tx, 'credit', settings.creditNotePrefix, when);
          final back = <String, num>{};
          for (final l in r.lines) {
            back[l.productId] = roundQty((back[l.productId] ?? 0) + l.qty);
          }
          final stock = restock && system.inventoryEnabled ? await _stockRead(tx, back.keys) : null;

          n.commit();
          final restocked = stock == null
              ? const <String, double>{}
              : _stockWrite(tx, actor, stock, back, StockMoveType.returnIn,
                  refType: 'credit_note', refId: cnRef.id, refNumber: n.number, date: when);
          final returned = {...inv.returnedQty};
          for (final l in r.lines) {
            returned['${l.line}'] = roundQty((returned['${l.line}'] ?? 0) + l.qty);
          }
          final credited = inv.creditedPaise + r.totalPaise;
          final c = inv.customer;
          tx.set(cnRef, {
            'number': n.number,
            'fy': n.fy,
            'date': Timestamp.fromDate(when),
            'customerId': inv.customerId,
            'customer': {
              'id': c.id, 'code': c.code, 'name': c.name, 'owner': c.owner,
              'phone': c.phone, 'address': c.address, 'place': c.place,
            },
            'invoiceId': inv.id,
            'invoiceNumber': inv.number,
            'salesmanId': inv.salesmanId,
            'salesmanName': inv.salesmanName,
            'lines': [for (final l in r.lines) l.toMap()],
            'totalPaise': r.totalPaise,
            'reason': why,
            'restocked': restocked.isNotEmpty,
            'restockedQty': restocked,
            'status': 'active',
            'createdBy': actor.uid,
            'createdByName': actor.name,
            'createdAt': FieldValue.serverTimestamp(),
          });
          tx.update(invRef, {
            'creditedPaise': credited,
            'returnedQty': returned,
            'balanceDuePaise': balanceDue(inv.grandTotalPaise, inv.amountPaidPaise, credited),
            'paymentStatus': paymentStatus(inv.grandTotalPaise, inv.amountPaidPaise + credited).name,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          tx.update(_db.doc('customers/${inv.customerId}'), {'ledgerNetPaise': FieldValue.increment(-r.totalPaise)});
          _log(tx, actor, 'creditnote.create', 'credit_note', cnRef.id,
              'Credit note ${n.number} for ${inv.number} (${c.name}): $why', null,
              {'total': r.totalPaise, 'items': r.lines.length, 'restocked': restocked.isNotEmpty});
          return (id: cnRef.id, number: n.number);
        });
      });

  Future<void> cancelCreditNote(AppUser? user, String id, String reason) => _guard(() async {
        final actor = _actor(user);
        if (!actor.isAdmin) _fail('Only an admin can do this.');
        final why = _str(reason, 300);
        if (why.isEmpty) _fail('Enter a reason for cancelling.');
        final system = await _system();
        final ref = _db.doc('credit_notes/$id');
        await _db.runTransaction((tx) async {
          final snap = await tx.get(ref);
          if (!snap.exists) _fail('Credit note not found.');
          final cn = CreditNote.fromDoc(snap);
          if (cn.cancelled) _fail('Credit note is already cancelled.');
          final invRef = _db.doc('invoices/${cn.invoiceId}');
          final invSnap = await tx.get(invRef);
          final restocked = {
            for (final e in (snap.data()!['restockedQty'] as Map? ?? const {}).entries)
              if (e.value is num) '${e.key}': -(e.value as num),
          };
          final stock = system.inventoryEnabled && restocked.isNotEmpty ? await _stockRead(tx, restocked.keys) : null;

          if (stock != null) {
            _stockWrite(tx, actor, stock, restocked, StockMoveType.returnCancel,
                refType: 'credit_note', refId: id, refNumber: cn.number);
          }
          tx.update(ref, {
            'status': 'cancelled',
            'cancelReason': why,
            'cancelledAt': FieldValue.serverTimestamp(),
            'cancelledBy': actor.uid,
            'cancelledByName': actor.name,
          });
          if (invSnap.exists) {
            final inv = Invoice.fromDoc(invSnap);
            final returned = {...inv.returnedQty};
            for (final l in cn.lines) {
              final left = roundQty((returned['${l.line}'] ?? 0) - l.qty);
              if (left > 0) {
                returned['${l.line}'] = left;
              } else {
                returned.remove('${l.line}');
              }
            }
            final credited = (inv.creditedPaise - cn.totalPaise).clamp(0, 1 << 52);
            tx.update(invRef, {
              'creditedPaise': credited,
              'returnedQty': returned,
              'balanceDuePaise': inv.cancelled ? 0 : balanceDue(inv.grandTotalPaise, inv.amountPaidPaise, credited),
              'paymentStatus': paymentStatus(inv.grandTotalPaise, inv.amountPaidPaise + credited).name,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
          tx.update(_db.doc('customers/${cn.customerId}'), {'ledgerNetPaise': FieldValue.increment(cn.totalPaise)});
          _log(tx, actor, 'creditnote.cancel', 'credit_note', id, 'Cancelled credit note ${cn.number}: $why',
              {'status': 'active', 'total': cn.totalPaise}, {'status': 'cancelled', 'reason': why});
        });
      });
}
