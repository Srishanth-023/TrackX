import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

Future<({FirebaseAuth auth, FirebaseFirestore firestore})>
configureFirebaseEmulator() async {
  const host = '10.0.2.2';
  // Firestore's platform delegate looks up the default app on first use.
  final app = await Firebase.initializeApp(
    name: defaultFirebaseAppName,
    demoProjectId: 'demo-trackx',
  );
  final auth = FirebaseAuth.instanceFor(app: app);
  await auth.useAuthEmulator(host, 9099);

  final firestore = FirebaseFirestore.instanceFor(app: app);
  firestore.settings = const Settings(persistenceEnabled: false);
  firestore.useFirestoreEmulator(host, 8180);
  return (auth: auth, firestore: firestore);
}
