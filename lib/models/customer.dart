import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/billing_calc.dart' show RateType;

/// Payment terms offered to shops, in days (0 = cash on delivery).
const paymentTermOptions = [0, 7, 15, 30, 45, 60];

String paymentTermsLabel(int days) => days == 0 ? 'Cash / Immediate' : '$days days credit';

/// A shop (`customers/{id}`). All active users can read every shop.
/// Money fields are integer paise.
class Customer {
  final String id;
  final String code;
  final String shopName;
  final String ownerName;
  final String phone;
  final String altPhone;
  final String address;
  final String place;
  final int openingBalance;
  final int? creditLimit;
  final int paymentTermsDays;
  final bool active;
  final DateTime? createdAt;

  /// Which rate list this shop is billed at (retail = selling rate).
  final RateType priceLevel;

  /// Invoices minus payments, maintained by Cloud Functions only.
  final int ledgerNet;

  /// What the shop owes now (negative = advance / credit).
  int get outstanding => openingBalance + ledgerNet;

  bool get overCreditLimit => creditLimit != null && outstanding > creditLimit!;

  const Customer({
    required this.id,
    required this.code,
    required this.shopName,
    required this.ownerName,
    required this.phone,
    this.altPhone = '',
    this.address = '',
    this.place = '',
    this.openingBalance = 0,
    this.creditLimit,
    this.paymentTermsDays = 0,
    this.active = true,
    this.createdAt,
    this.priceLevel = RateType.selling,
    this.ledgerNet = 0,
  });

  factory Customer.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return Customer(
      id: doc.id,
      code: d['code'] as String? ?? '',
      shopName: d['shopName'] as String? ?? '',
      ownerName: d['ownerName'] as String? ?? '',
      phone: d['phone'] as String? ?? '',
      altPhone: d['altPhone'] as String? ?? '',
      address: d['address'] as String? ?? '',
      place: d['place'] as String? ?? '',
      openingBalance: (d['openingBalancePaise'] as num?)?.toInt() ?? 0,
      creditLimit: (d['creditLimitPaise'] as num?)?.toInt(),
      paymentTermsDays: (d['paymentTermsDays'] as num?)?.toInt() ?? 0,
      active: d['active'] as bool? ?? true,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
      priceLevel: RateType.fromName(d['priceLevel'] as String?),
      ledgerNet: (d['ledgerNetPaise'] as num?)?.toInt() ?? 0,
    );
  }

  /// Editable fields. `code` is assigned once by the repository on create.
  Map<String, dynamic> toMap() => {
        'shopName': shopName,
        'shopNameLower': shopName.toLowerCase(),
        'ownerName': ownerName,
        'phone': phone,
        'altPhone': altPhone,
        'address': address,
        'place': place,
        'openingBalancePaise': openingBalance,
        'creditLimitPaise': creditLimit,
        'paymentTermsDays': paymentTermsDays,
        'active': active,
        'priceLevel': priceLevel.name,
      };

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return shopName.toLowerCase().contains(q) ||
        ownerName.toLowerCase().contains(q) ||
        place.toLowerCase().contains(q) ||
        code.toLowerCase().contains(q) ||
        phone.contains(q) ||
        altPhone.contains(q);
  }
}
