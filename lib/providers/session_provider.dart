import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/app_user.dart';
import '../services/auth_service.dart';
import '../services/user_repository.dart';

enum SessionStatus { loading, signedOut, ready }

/// Who is signed in and their role. Drives routing (it is the router's
/// `refreshListenable`) and binds the data providers.
class SessionProvider extends ChangeNotifier {
  SessionProvider(this._fbAuth, this.auth, this._users) {
    _authSub = _fbAuth.authStateChanges().listen(_onAuthChanged);
  }

  final FirebaseAuth _fbAuth;
  final AuthService auth;
  final UserRepository _users;

  StreamSubscription<User?>? _authSub;
  StreamSubscription<AppUser?>? _profileSub;
  bool _bootstrapping = false;

  SessionStatus status = SessionStatus.loading;
  AppUser? user;

  /// A message for the login screen (e.g. "account deactivated").
  String? notice;

  bool get isAdmin => user?.isAdmin ?? false;

  void _onAuthChanged(User? fbUser) {
    _profileSub?.cancel();
    if (fbUser == null) {
      user = null;
      status = SessionStatus.signedOut;
      notifyListeners();
      return;
    }
    status = SessionStatus.loading;
    notifyListeners();
    _profileSub = _users.watch(fbUser.uid).listen(
      (profile) {
        if (profile == null && _bootstrapping) return; // profile is being written
        if (profile == null || !profile.active) {
          notice = profile == null
              ? 'No staff profile exists for this account. Contact the administrator.'
              : 'Your account has been deactivated. Contact the administrator.';
          _fbAuth.signOut();
          return;
        }
        user = profile;
        status = SessionStatus.ready;
        notifyListeners();
      },
      onError: (Object e) {
        notice = 'Could not load your profile. Please try again.';
        _fbAuth.signOut();
      },
    );
  }

  Future<void> signIn(String identifier, String password) {
    notice = null;
    return auth.signIn(identifier, password);
  }

  Future<void> signOut() {
    notice = null;
    return auth.signOut();
  }

  Future<void> createFirstAdmin({
    required String name,
    required String email,
    required String password,
    required String phone,
  }) async {
    notice = null;
    _bootstrapping = true;
    try {
      await auth.createFirstAdmin(name: name, email: email, password: password, phone: phone);
    } finally {
      _bootstrapping = false;
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _profileSub?.cancel();
    super.dispose();
  }
}
