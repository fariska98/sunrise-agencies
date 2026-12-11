import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/billing_calc.dart';
import '../core/stock_calc.dart';

export '../core/billing_calc.dart' show LineItem, PaymentStatus, RateType;
export '../core/stock_calc.dart' show CreditLine;

DateTime _date(Object? v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : DateTime.fromMillisecondsSinceEpoch(0));
DateTime? _dateOrNull(Object? v) => v is Timestamp ? v.toDate() : null;
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
String _s(Object? v) => v as String? ?? '';

/// The shop details copied onto each document when it is created, so old
/// bills keep showing the shop as it was.
class PartySnapshot {
  const PartySnapshot({
    required this.id,
    required this.code,
    required this.name,
    this.owner = '',
    this.phone = '',
    this.address = '',
    this.place = '',
  });
  final String id;
  final String code;
  final String name;
  final String owner;
  final String phone;
  final String address;
  final String place;

  factory PartySnapshot.fromMap(Map<String, dynamic>? m) => PartySnapshot(
        id: _s(m?['id']),
        code: _s(m?['code']),
        name: _s(m?['name']),
        owner: _s(m?['owner']),
        phone: _s(m?['phone']),
        address: _s(m?['address']),
        place: _s(m?['place']),
      );
}

List<LineItem> _items(Object? v) =>
    [for (final m in (v as List? ?? const [])) LineItem.fromMap(Map<String, dynamic>.from(m as Map))];

// ---------------------------------------------------------------- Orders

enum OrderStatus {
  draft('Draft'),
  pending('Pending'),
  confirmed('Confirmed'),
  processing('Processing'),
  completed('Completed'),
  cancelled('Cancelled');

  const OrderStatus(this.label);
  final String label;

  static OrderStatus fromName(String? v) =>
      OrderStatus.values.firstWhere((s) => s.name == v, orElse: () => OrderStatus.pending);

  bool get isOpen => this != completed && this != cancelled;
}

class SalesOrder {
  const SalesOrder({
    required this.id,
    required this.number,
    required this.date,
    required this.customerId,
    required this.customer,
    required this.salesmanId,
    required this.salesmanName,
    required this.rateType,
    required this.items,
    required this.subtotalPaise,
    required this.discountPaise,
    required this.totalPaise,
    required this.status,
    this.notes = '',
    this.invoiceId,
    this.invoiceNumber,
  });

  final String id;
  final String number;
  final DateTime date;
  final String customerId;
  final PartySnapshot customer;
  final String salesmanId;
  final String salesmanName;
  final RateType rateType;
  final List<LineItem> items;
  final int subtotalPaise;
  final int discountPaise;
  final int totalPaise;
  final OrderStatus status;
  final String notes;
  final String? invoiceId;
  final String? invoiceNumber;

  factory SalesOrder.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return SalesOrder(
      id: doc.id,
      number: _s(d['number']),
      date: _date(d['date']),
      customerId: _s(d['customerId']),
      customer: PartySnapshot.fromMap(d['customer'] as Map<String, dynamic>?),
      salesmanId: _s(d['salesmanId']),
      salesmanName: _s(d['salesmanName']),
      rateType: RateType.fromName(d['rateType'] as String?),
      items: _items(d['items']),
      subtotalPaise: _int(d['subtotalPaise']),
      discountPaise: _int(d['discountPaise']),
      totalPaise: _int(d['totalPaise']),
      status: OrderStatus.fromName(d['status'] as String?),
      notes: _s(d['notes']),
      invoiceId: d['invoiceId'] as String?,
      invoiceNumber: d['invoiceNumber'] as String?,
    );
  }

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    return number.toLowerCase().contains(s) ||
        customer.name.toLowerCase().contains(s) ||
        customer.code.toLowerCase().contains(s) ||
        salesmanName.toLowerCase().contains(s);
  }
}

// ---------------------------------------------------------------- Invoices

class Invoice {
  const Invoice({
    required this.id,
    required this.number,
    required this.date,
    required this.customerId,
    required this.customer,
    required this.salesmanId,
    required this.salesmanName,
    required this.rateType,
    required this.items,
    required this.subtotalPaise,
    required this.itemDiscountPaise,
    required this.extraDiscountPaise,
    required this.discountPaise,
    required this.additionalChargesPaise,
    required this.grandTotalPaise,
    required this.amountPaidPaise,
    required this.balanceDuePaise,
    required this.paymentStatus,
    required this.cancelled,
    required this.revision,
    this.orderId,
    this.orderNumber,
    this.chargesNote = '',
    this.notes = '',
    this.cancelReason = '',
    this.createdByName = '',
    this.updatedAt,
    this.updatedByName = '',
    this.creditedPaise = 0,
    this.returnedQty = const {},
  });

  final String id;
  final String number;
  final DateTime date;
  final String customerId;
  final PartySnapshot customer;
  final String salesmanId;
  final String salesmanName;
  final RateType rateType;
  final List<LineItem> items;
  final int subtotalPaise;
  final int itemDiscountPaise;
  final int extraDiscountPaise;
  final int discountPaise;
  final int additionalChargesPaise;
  final int grandTotalPaise;
  final int amountPaidPaise;
  final int balanceDuePaise;
  final PaymentStatus paymentStatus;
  final bool cancelled;
  final int revision;
  final String? orderId;
  final String? orderNumber;
  final String chargesNote;
  final String notes;
  final String cancelReason;
  final String createdByName;
  final DateTime? updatedAt;
  final String updatedByName;

  /// Value of active credit notes (returns) against this invoice.
  final int creditedPaise;

  /// Quantity returned so far, by line index ("0", "1", ...).
  final Map<String, num> returnedQty;

  bool get hasReturns => creditedPaise > 0 || returnedQty.values.any((q) => q > 0);

  num returnedOf(int line) => returnedQty['$line'] ?? 0;

  factory Invoice.fromMap(String id, Map<String, dynamic> d) => Invoice(
        id: id,
        number: _s(d['number']),
        date: _date(d['date']),
        customerId: _s(d['customerId']),
        customer: PartySnapshot.fromMap(d['customer'] as Map<String, dynamic>?),
        salesmanId: _s(d['salesmanId']),
        salesmanName: _s(d['salesmanName']),
        rateType: RateType.fromName(d['rateType'] as String?),
        items: _items(d['items']),
        subtotalPaise: _int(d['subtotalPaise']),
        itemDiscountPaise: _int(d['itemDiscountPaise']),
        extraDiscountPaise: _int(d['extraDiscountPaise']),
        discountPaise: _int(d['discountPaise']),
        additionalChargesPaise: _int(d['additionalChargesPaise']),
        grandTotalPaise: _int(d['grandTotalPaise']),
        amountPaidPaise: _int(d['amountPaidPaise']),
        balanceDuePaise: _int(d['balanceDuePaise']),
        paymentStatus: PaymentStatus.fromName(d['paymentStatus'] as String?),
        cancelled: d['status'] == 'cancelled',
        revision: _int(d['revision']) == 0 ? 1 : _int(d['revision']),
        orderId: d['orderId'] as String?,
        orderNumber: d['orderNumber'] as String?,
        chargesNote: _s(d['chargesNote']),
        notes: _s(d['notes']),
        cancelReason: _s(d['cancelReason']),
        createdByName: _s(d['createdByName']),
        updatedAt: _dateOrNull(d['updatedAt']),
        updatedByName: _s(d['updatedByName'] ?? d['revisedByName']),
        creditedPaise: _int(d['creditedPaise']),
        returnedQty: {
          for (final e in (d['returnedQty'] as Map? ?? const {}).entries)
            if (e.value is num) '${e.key}': e.value as num,
        },
      );

  factory Invoice.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) => Invoice.fromMap(doc.id, doc.data() ?? const {});

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    return number.toLowerCase().contains(s) ||
        customer.name.toLowerCase().contains(s) ||
        customer.code.toLowerCase().contains(s) ||
        customer.place.toLowerCase().contains(s) ||
        (orderNumber?.toLowerCase().contains(s) ?? false) ||
        salesmanName.toLowerCase().contains(s);
  }
}

/// A saved earlier version of an invoice (`invoices/{id}/revisions/{n}`).
class InvoiceRevision {
  const InvoiceRevision(this.invoice, this.revisedAt, this.revisedByName);
  final Invoice invoice;
  final DateTime? revisedAt;
  final String revisedByName;

  factory InvoiceRevision.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return InvoiceRevision(Invoice.fromMap(doc.id, d), _dateOrNull(d['revisedAt']), _s(d['revisedByName']));
  }
}

// ---------------------------------------------------------------- Payments

enum PaymentMethod {
  cash('Cash'),
  upi('UPI'),
  bank('Bank transfer'),
  cheque('Cheque'),
  other('Other');

  const PaymentMethod(this.label);
  final String label;

  static PaymentMethod fromName(String? v) =>
      PaymentMethod.values.firstWhere((m) => m.name == v, orElse: () => PaymentMethod.other);

  bool get needsReference => this == bank || this == cheque;
}

class Payment {
  const Payment({
    required this.id,
    required this.number,
    required this.date,
    required this.customerId,
    required this.customerName,
    required this.customerCode,
    required this.customerPlace,
    required this.amountPaise,
    required this.method,
    required this.collectedById,
    required this.collectedByName,
    required this.voided,
    this.invoiceId,
    this.invoiceNumber,
    this.reference = '',
    this.remarks = '',
    this.voidReason = '',
  });

  final String id;
  final String number;
  final DateTime date;
  final String customerId;
  final String customerName;
  final String customerCode;
  final String customerPlace;
  final int amountPaise;
  final PaymentMethod method;
  final String collectedById;
  final String collectedByName;
  final bool voided;
  final String? invoiceId;
  final String? invoiceNumber;
  final String reference;
  final String remarks;
  final String voidReason;

  factory Payment.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    final c = d['customer'] as Map<String, dynamic>? ?? const {};
    return Payment(
      id: doc.id,
      number: _s(d['number']),
      date: _date(d['date']),
      customerId: _s(d['customerId']),
      customerName: _s(c['name']),
      customerCode: _s(c['code']),
      customerPlace: _s(c['place']),
      amountPaise: _int(d['amountPaise']),
      method: PaymentMethod.fromName(d['method'] as String?),
      collectedById: _s(d['collectedById']),
      collectedByName: _s(d['collectedByName']),
      voided: d['status'] == 'void',
      invoiceId: d['invoiceId'] as String?,
      invoiceNumber: d['invoiceNumber'] as String?,
      reference: _s(d['reference']),
      remarks: _s(d['remarks']),
      voidReason: _s(d['voidReason']),
    );
  }

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    return number.toLowerCase().contains(s) ||
        customerName.toLowerCase().contains(s) ||
        customerCode.toLowerCase().contains(s) ||
        (invoiceNumber?.toLowerCase().contains(s) ?? false) ||
        reference.toLowerCase().contains(s) ||
        collectedByName.toLowerCase().contains(s);
  }
}

// ---------------------------------------------------------------- Credit notes (Phase 4)

/// A return against an invoice (`credit_notes/{id}`). Lowers the shop's
/// balance by [totalPaise]; with [restocked] the goods went back into stock.
class CreditNote {
  const CreditNote({
    required this.id,
    required this.number,
    required this.date,
    required this.customerId,
    required this.customer,
    required this.invoiceId,
    required this.invoiceNumber,
    required this.salesmanId,
    required this.lines,
    required this.totalPaise,
    required this.reason,
    required this.restocked,
    required this.cancelled,
    this.createdByName = '',
    this.cancelReason = '',
  });

  final String id;
  final String number;
  final DateTime date;
  final String customerId;
  final PartySnapshot customer;
  final String invoiceId;
  final String invoiceNumber;
  final String salesmanId;
  final List<CreditLine> lines;
  final int totalPaise;
  final String reason;
  final bool restocked;
  final bool cancelled;
  final String createdByName;
  final String cancelReason;

  factory CreditNote.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return CreditNote(
      id: doc.id,
      number: _s(d['number']),
      date: _date(d['date']),
      customerId: _s(d['customerId']),
      customer: PartySnapshot.fromMap(d['customer'] as Map<String, dynamic>?),
      invoiceId: _s(d['invoiceId']),
      invoiceNumber: _s(d['invoiceNumber']),
      salesmanId: _s(d['salesmanId']),
      lines: [for (final m in (d['lines'] as List? ?? const [])) CreditLine.fromMap(Map<String, dynamic>.from(m as Map))],
      totalPaise: _int(d['totalPaise']),
      reason: _s(d['reason']),
      restocked: d['restocked'] == true,
      cancelled: d['status'] == 'cancelled',
      createdByName: _s(d['createdByName']),
      cancelReason: _s(d['cancelReason']),
    );
  }

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    return number.toLowerCase().contains(s) ||
        invoiceNumber.toLowerCase().contains(s) ||
        customer.name.toLowerCase().contains(s) ||
        customer.code.toLowerCase().contains(s) ||
        reason.toLowerCase().contains(s);
  }
}

// ---------------------------------------------------------------- Settings

/// `settings/company`: business details printed on bills, numbering and
/// billing policy. Readable by all staff, editable by the admin.
class CompanySettings {
  const CompanySettings({
    this.name = 'Sunrise Agencies',
    this.tagline = 'Hardware Distribution',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.invoicePrefix = 'INV',
    this.orderPrefix = 'ORD',
    this.receiptPrefix = 'RCT',
    this.creditNotePrefix = 'CN',
    this.salesmanMaxDiscountPercent = 0,
    this.bankName = '',
    this.bankAccount = '',
    this.bankIfsc = '',
    this.upiId = '',
    this.invoiceFooter = 'Thank you for your business!',
    this.terms = '',
  });

  final String name;
  final String tagline;
  final String address;
  final String phone;
  final String email;
  final String invoicePrefix;
  final String orderPrefix;
  final String receiptPrefix;
  final String creditNotePrefix;
  final num salesmanMaxDiscountPercent;
  final String bankName;
  final String bankAccount;
  final String bankIfsc;
  final String upiId;
  final String invoiceFooter;
  final String terms;

  bool get hasBankDetails => bankAccount.isNotEmpty || upiId.isNotEmpty;

  factory CompanySettings.fromMap(Map<String, dynamic>? d) {
    if (d == null) return const CompanySettings();
    String s(String k, String def) => (d[k] as String?)?.trim().isNotEmpty == true ? (d[k] as String).trim() : def;
    return CompanySettings(
      name: s('name', 'Sunrise Agencies'),
      tagline: s('tagline', ''),
      address: s('address', ''),
      phone: s('phone', ''),
      email: s('email', ''),
      invoicePrefix: s('invoicePrefix', 'INV'),
      orderPrefix: s('orderPrefix', 'ORD'),
      receiptPrefix: s('receiptPrefix', 'RCT'),
      creditNotePrefix: s('creditNotePrefix', 'CN'),
      salesmanMaxDiscountPercent: d['salesmanMaxDiscountPercent'] as num? ?? 0,
      bankName: s('bankName', ''),
      bankAccount: s('bankAccount', ''),
      bankIfsc: s('bankIfsc', ''),
      upiId: s('upiId', ''),
      invoiceFooter: s('invoiceFooter', ''),
      terms: s('terms', ''),
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'tagline': tagline,
        'address': address,
        'phone': phone,
        'email': email,
        'invoicePrefix': invoicePrefix,
        'orderPrefix': orderPrefix,
        'receiptPrefix': receiptPrefix,
        'creditNotePrefix': creditNotePrefix,
        'salesmanMaxDiscountPercent': salesmanMaxDiscountPercent,
        'bankName': bankName,
        'bankAccount': bankAccount,
        'bankIfsc': bankIfsc,
        'upiId': upiId,
        'invoiceFooter': invoiceFooter,
        'terms': terms,
      };
}
