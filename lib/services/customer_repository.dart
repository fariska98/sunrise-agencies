import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_user.dart';
import '../models/customer.dart';
import 'audit_service.dart';

class CustomerRepository {
  CustomerRepository(this._db, this._audit);
  final FirebaseFirestore _db;
  final AuditService _audit;

  CollectionReference<Map<String, dynamic>> get _col => _db.collection('customers');
  DocumentReference<Map<String, dynamic>> get _counter => _db.doc('counters/customers');

  Stream<List<Customer>> watchAll() => _col
      .orderBy('shopNameLower')
      .snapshots()
      .map((q) => q.docs.map(Customer.fromDoc).toList());

  /// Creates a shop with the next sequential code (SHP-0001, SHP-0002, ...).
  Future<String> create(AppUser actor, Customer c) async {
    final ref = _col.doc();
    await _db.runTransaction((tx) async {
      final snap = await tx.get(_counter);
      final next = (snap.data()?['next'] as num?)?.toInt() ?? 1;
      final code = 'SHP-${next.toString().padLeft(4, '0')}';
      final data = {...c.toMap(), 'code': code};
      tx.set(_counter, {'next': next + 1});
      tx.set(ref, {
        ...data,
        'createdAt': FieldValue.serverTimestamp(),
        'createdBy': actor.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      _audit.addToTransaction(
        tx,
        _audit.entry(
          actor: actor,
          action: 'customer.create',
          entityType: 'customer',
          entityId: ref.id,
          summary: 'Added shop $code – ${c.shopName}',
          after: data,
        ),
      );
    });
    return ref.id;
  }

  Future<void> update(AppUser actor, Customer before, Customer after) async {
    final (b, a) = AuditService.diff(before.toMap(), after.toMap());
    if (b.isEmpty) return;
    final batch = _db.batch()
      ..update(_col.doc(before.id), {
        ...after.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': actor.uid,
      });
    final onlyStatus = a.length == 1 && a.containsKey('active');
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: onlyStatus ? (after.active ? 'customer.activate' : 'customer.deactivate') : 'customer.update',
        entityType: 'customer',
        entityId: before.id,
        summary: '${onlyStatus ? (after.active ? 'Activated' : 'Deactivated') : 'Updated'} shop ${before.code} – ${after.shopName}',
        before: b,
        after: a,
      ),
    );
    await batch.commit();
  }
}
