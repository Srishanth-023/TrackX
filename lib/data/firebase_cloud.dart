import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../features/onboarding/auth_session.dart';

Future<({FirebaseAuth auth, FirebaseFirestore firestore})>
configureFirebaseCloud(
  FirebaseOptions options, {
  Duration initTimeout = const Duration(seconds: 15),
}) async {
  try {
    final app = Firebase.apps.isEmpty
        ? await Firebase.initializeApp(options: options).timeout(initTimeout)
        : Firebase.app();
    if (app.options.projectId != options.projectId ||
        app.options.appId != options.appId) {
      throw StateError('TrackX could not verify the configured Firebase app.');
    }
    await FirebaseAppCheck.instanceFor(app: app)
        .activate(providerAndroid: const AndroidPlayIntegrityProvider())
        .timeout(initTimeout);
    final firestore = FirebaseFirestore.instanceFor(app: app);
    firestore.settings = const Settings(persistenceEnabled: false);
    return (auth: FirebaseAuth.instanceFor(app: app), firestore: firestore);
  } on TimeoutException {
    throw const OnboardingFailure(
      'Connection timed out while starting TrackX services. Check your connection and try again.',
    );
  }
}
