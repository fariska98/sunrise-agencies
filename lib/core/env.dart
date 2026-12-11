import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Build with `--dart-define=USE_EMULATORS=true` to run against the local
/// Firebase emulators (`firebase emulators:start`) instead of production.
const kUseEmulators = bool.fromEnvironment('USE_EMULATORS');

/// Region of the Cloud Functions (same as Firestore: Mumbai).
const kFunctionsRegion = 'asia-south1';

FirebaseFunctions billingFunctions() => FirebaseFunctions.instanceFor(region: kFunctionsRegion);

Future<void> connectAuthEmulator(FirebaseAuth auth) async {
  if (kUseEmulators) await auth.useAuthEmulator('localhost', 9099);
}

Future<void> connectEmulators() async {
  if (!kUseEmulators) return;
  await connectAuthEmulator(FirebaseAuth.instance);
  FirebaseFirestore.instance.useFirestoreEmulator('localhost', 8080);
  billingFunctions().useFunctionsEmulator('localhost', 5001);
}
