import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../core/env.dart';
import '../firebase_options.dart';
import '../models/app_user.dart';
import 'audit_service.dart';
import 'auth_service.dart';

class UserRepository {
  UserRepository(this._db, this._audit);
  final FirebaseFirestore _db;
  final AuditService _audit;

  CollectionReference<Map<String, dynamic>> get _users => _db.collection('users');
  DocumentReference<Map<String, dynamic>> _username(String u) => _db.doc('usernames/$u');

  /// Server-confirmed profile only: a locally-pending write (e.g. while the
  /// first admin is being created) is skipped, otherwise the app would start
  /// queries the server's security rules would still reject.
  Stream<AppUser?> watch(String uid) => _users
      .doc(uid)
      .snapshots(includeMetadataChanges: true)
      .where((s) => !s.metadata.hasPendingWrites)
      .map((s) => s.exists ? AppUser.fromDoc(s) : null);

  /// Admin only (rules deny salesmen listing users).
  Stream<List<AppUser>> watchAll() => _users
      .orderBy('name')
      .snapshots()
      .map((q) => q.docs.map(AppUser.fromDoc).toList());

  /// Creates the Firebase Auth account through a temporary secondary app, so
  /// the admin stays signed in, then writes the profile as the admin.
  Future<void> createSalesman({
    required AppUser actor,
    required String name,
    required String email,
    required String password,
    required String phone,
    String? username,
    String? employeeId,
  }) async {
    final uname = _normUsername(username);
    if (uname != null && (await _username(uname).get()).exists) {
      throw AppException('Username "$uname" is already taken.');
    }

    final app = await Firebase.initializeApp(
      name: 'create-user-${DateTime.now().microsecondsSinceEpoch}',
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final String uid;
    try {
      final auth = FirebaseAuth.instanceFor(app: app);
      await connectAuthEmulator(auth);
      final cred = await auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
      uid = cred.user!.uid;
      await auth.signOut();
    } on FirebaseAuthException catch (e) {
      throw AppException(describeAuthError(e));
    } finally {
      await app.delete();
    }

    final profile = AppUser(
      uid: uid,
      name: name.trim(),
      email: email.trim().toLowerCase(),
      username: uname,
      phone: phone.trim(),
      employeeId: _blankToNull(employeeId),
      role: UserRole.salesman,
    );
    final batch = _db.batch()
      ..set(_users.doc(uid), {...profile.toMap(), 'createdAt': FieldValue.serverTimestamp()});
    if (uname != null) batch.set(_username(uname), {'uid': uid, 'email': profile.email});
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: 'user.create',
        entityType: 'user',
        entityId: uid,
        summary: 'Created salesman ${profile.name}',
        after: profile.toMap(),
      ),
    );
    await batch.commit();
  }

  /// Updates profile fields. Email can't be changed from the client
  /// (that needs the Firebase Admin SDK).
  Future<void> updateUser({
    required AppUser actor,
    required AppUser before,
    required String name,
    required String phone,
    String? username,
    String? employeeId,
    bool? active,
  }) async {
    final uname = _normUsername(username);
    final after = AppUser(
      uid: before.uid,
      name: name.trim(),
      email: before.email,
      username: uname,
      phone: phone.trim(),
      employeeId: _blankToNull(employeeId),
      role: before.role,
      active: active ?? before.active,
    );
    final batch = _db.batch()..update(_users.doc(before.uid), after.toMap());

    if (uname != before.username) {
      if (uname != null) {
        if ((await _username(uname).get()).exists) {
          throw AppException('Username "$uname" is already taken.');
        }
        batch.set(_username(uname), {'uid': before.uid, 'email': before.email});
      }
      if (before.username != null) batch.delete(_username(before.username!));
    }

    final (b, a) = AuditService.diff(before.toMap(), after.toMap());
    if (b.isEmpty) return;
    _audit.addToBatch(
      batch,
      _audit.entry(
        actor: actor,
        action: a.containsKey('active') && a.length == 1
            ? (after.active ? 'user.activate' : 'user.deactivate')
            : 'user.update',
        entityType: 'user',
        entityId: before.uid,
        summary: 'Updated ${after.role.label.toLowerCase()} ${after.name}',
        before: b,
        after: a,
      ),
    );
    await batch.commit();
  }

  Future<void> setActive(AppUser actor, AppUser user, bool active) => updateUser(
        actor: actor,
        before: user,
        name: user.name,
        phone: user.phone,
        username: user.username,
        employeeId: user.employeeId,
        active: active,
      );

  /// Lets a user edit their own name and phone (rules restrict to these keys).
  Future<void> updateOwnProfile(String uid, {required String name, required String phone}) =>
      _users.doc(uid).update({'name': name.trim(), 'phone': phone.trim()});

  static String? _normUsername(String? u) {
    final v = u?.trim().toLowerCase();
    return (v == null || v.isEmpty) ? null : v;
  }

  static String? _blankToNull(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();
}
