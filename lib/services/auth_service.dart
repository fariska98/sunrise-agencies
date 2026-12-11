import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Thrown with a message that is safe to show to the user.
class AppException implements Exception {
  AppException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AuthService {
  AuthService(this._auth, this._db);
  final FirebaseAuth _auth;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _bootstrapRef => _db.doc('settings/bootstrap');

  /// Accepts an email address or a username (resolved via `usernames/{name}`).
  Future<void> signIn(String identifier, String password) async {
    final email = await _resolveEmail(identifier);
    try {
      await _auth.signInWithEmailAndPassword(email: email, password: password);
    } on FirebaseAuthException catch (e) {
      throw AppException(describeAuthError(e));
    }
  }

  Future<void> sendPasswordReset(String identifier) async {
    final email = await _resolveEmail(identifier);
    try {
      await _auth.sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (e) {
      // Don't reveal whether an account exists.
      if (e.code == 'user-not-found') return;
      throw AppException(describeAuthError(e));
    }
  }

  Future<void> signOut() => _auth.signOut();

  Future<void> changePassword(String current, String next) async {
    final user = _auth.currentUser;
    if (user == null || user.email == null) throw AppException('You are signed out.');
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: user.email!, password: current),
      );
      await user.updatePassword(next);
    } on FirebaseAuthException catch (e) {
      throw AppException(describeAuthError(e));
    }
  }

  /// True until the first admin account has been created.
  Future<bool> needsFirstAdmin() async {
    try {
      return !(await _bootstrapRef.get()).exists;
    } on FirebaseException {
      return false;
    }
  }

  /// One-time setup: creates the first admin. Security rules only allow this
  /// while `settings/bootstrap` does not exist, and it's created in the same batch.
  Future<void> createFirstAdmin({
    required String name,
    required String email,
    required String password,
    required String phone,
  }) async {
    final UserCredential cred;
    try {
      cred = await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
    } on FirebaseAuthException catch (e) {
      throw AppException(describeAuthError(e));
    }
    final uid = cred.user!.uid;
    final batch = _db.batch()
      ..set(_db.doc('users/$uid'), {
        'name': name.trim(),
        'email': email.trim().toLowerCase(),
        'username': null,
        'phone': phone.trim(),
        'employeeId': null,
        'role': 'admin',
        'active': true,
        'createdAt': FieldValue.serverTimestamp(),
      })
      ..set(_bootstrapRef, {'done': true, 'adminUid': uid, 'at': FieldValue.serverTimestamp()});
    try {
      await batch.commit();
    } on FirebaseException {
      await cred.user!.delete();
      await _auth.signOut();
      throw AppException('Setup has already been completed. Sign in with the admin account.');
    }
  }

  Future<String> _resolveEmail(String identifier) async {
    final id = identifier.trim().toLowerCase();
    if (id.contains('@')) return id;
    final snap = await _db.doc('usernames/$id').get();
    final email = snap.data()?['email'] as String?;
    if (email == null) throw AppException('No account found with that username.');
    return email;
  }
}

String describeAuthError(FirebaseAuthException e) => switch (e.code) {
      'invalid-credential' || 'wrong-password' || 'user-not-found' || 'invalid-login-credentials' =>
        'Incorrect email/username or password.',
      'invalid-email' => 'That email address is not valid.',
      'user-disabled' => 'This account has been disabled.',
      'too-many-requests' => 'Too many attempts. Please wait a few minutes and try again.',
      'email-already-in-use' => 'An account with this email already exists.',
      'weak-password' => 'Password is too weak. Use at least 8 characters.',
      'network-request-failed' => 'Network error. Check your internet connection.',
      'requires-recent-login' => 'Please sign in again and retry.',
      'operation-not-allowed' =>
        'Email/password sign-in is not enabled for this Firebase project yet.',
      _ => e.message ?? 'Authentication failed (${e.code}).',
    };
