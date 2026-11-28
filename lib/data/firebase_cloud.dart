import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

Future<({FirebaseAuth auth, FirebaseFirestore firestore})>
configureFirebaseCloud(FirebaseOptions options) async {
  final app = await Firebase.initializeApp(options: options);
  if (app.options.projectId != options.projectId ||
      app.options.appId != options.appId) {
    throw StateError('TrackX could not verify the configured Firebase app.');
  }
  await FirebaseAppCheck.instanceFor(app: app)
      .activate(providerAndroid: const AndroidPlayIntegrityProvider());
  final firestore = FirebaseFirestore.instanceFor(app: app);
  firestore.settings = const Settings(persistenceEnabled: false);
  return (auth: FirebaseAuth.instanceFor(app: app), firestore: firestore);
}
