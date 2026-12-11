// Firebase configuration for the `sunrise-agencies-app` project.
// Generated from `firebase apps:sdkconfig WEB` (web is the only target in v1).
// These values are public identifiers, not secrets: access is controlled by
// Firestore Security Rules (see firestore.rules).
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show kIsWeb;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    throw UnsupportedError(
      'Sunrise Agencies v1 is a web application. Run with `flutter run -d chrome`.',
    );
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyDQxnDHBbuE9vUVM_2OZ70hLY1k4040dUc',
    appId: '1:44970159233:web:58fbc6a69a49d136a63180',
    messagingSenderId: '44970159233',
    projectId: 'sunrise-agencies-app',
    authDomain: 'sunrise-agencies-app.firebaseapp.com',
    storageBucket: 'sunrise-agencies-app.firebasestorage.app',
  );
}
