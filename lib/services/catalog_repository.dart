import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_user.dart';
import '../models/catalog_item.dart';
import 'audit_service.dart';
import 'auth_service.dart';

/// Categories and brands.
class CatalogRepository {
  CatalogRepository(this._db, this._audit);
  final FirebaseFirestore _db;
  final AuditService _audit;

  CollectionReference<Map<String, dynamic>> _col(CatalogKind k) => _db.collection(k.collection);

  Stream<List<CatalogItem>> watch(CatalogKind kind) => _col(kind)
      .orderBy('nameLower')
      .snapshots()
      .map((q) => q.docs.map(CatalogItem.fromDoc).toList());

  /// Returns the new id. Callers check for duplicate names first.
  Future<String> add(AppUser actor, CatalogKind kind, String name) async {
    final ref = _col(kind).doc();
    final data = _data(name, true);
    final batch = _db.batch()..set(ref, {...data, 'createdAt': FieldValue.serverTimestamp()});
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: '${kind.name}.create',
        entityType: kind.name,
        entityId: ref.id,
        summary: 'Added ${kind.label.toLowerCase()} "${name.trim()}"',
        after: data,
      ),
    );
    await batch.commit();
    return ref.id;
  }

  Future<void> update(AppUser actor, CatalogKind kind, CatalogItem before, {String? name, bool? active}) async {
    final after = _data(name ?? before.name, active ?? before.active);
    final (b, a) = AuditService.diff(_data(before.name, before.active), after);
    if (b.isEmpty) return;
    final batch = _db.batch()..update(_col(kind).doc(before.id), after);
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: '${kind.name}.update',
        entityType: kind.name,
        entityId: before.id,
        summary: 'Updated ${kind.label.toLowerCase()} "${after['name']}"',
        before: b,
        after: a,
      ),
    );
    await batch.commit();
  }

  static Map<String, dynamic> _data(String name, bool active) {
    final n = name.trim();
    if (n.isEmpty) throw AppException('Name is required.');
    return {'name': n, 'nameLower': n.toLowerCase(), 'active': active};
  }
}
