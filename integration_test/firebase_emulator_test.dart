import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Android starts against the demo project and Firestore denies reads',
    (tester) async {
      app.main();
      await tester.pumpAndSettle();

      expect(
        find.text('No wallet balances are available yet.'),
        findsOneWidget,
      );
      expect(find.text('Sample balances'), findsNothing);

      final firebase = Firebase.app();
      expect(firebase.options.projectId, 'demo-trackx');
      final firestore = FirebaseFirestore.instanceFor(app: firebase);
      await expectLater(
        firestore
            .doc('foundationSmoke/denied')
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 15)),
        throwsA(
          isA<FirebaseException>().having(
            (error) => error.code,
            'code',
            'permission-denied',
          ),
        ),
      );
    },
  );
}
