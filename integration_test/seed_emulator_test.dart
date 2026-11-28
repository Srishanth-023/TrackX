import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:trackx/data/firebase_account_setup_repository.dart';
import 'package:trackx/data/firebase_emulator.dart';
import 'package:trackx/data/firebase_ledger_repository.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';

enum _Dataset { empty, single, typical, large }

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const selection = String.fromEnvironment('TRACKX_SEED');
  testWidgets(
    'seed a new synthetic account in the TrackX emulators',
    (tester) async {
      const environment = String.fromEnvironment('TRACKX_ENV');
      if (!kDebugMode || environment != 'emulator') {
        throw StateError('Seeding requires TRACKX_ENV=emulator in debug mode.');
      }
      final dataset = _Dataset.values.byName(selection);
      const largeRows = int.fromEnvironment(
        'TRACKX_STRESS_ROWS',
        defaultValue: 245,
      );
      if (largeRows < 5 || largeRows > 1000) {
        throw StateError(
          'The synthetic large dataset supports 5 to 1,000 rows.',
        );
      }
      final firebase = await configureFirebaseEmulator();
      if (firebase.firestore.app.options.projectId != 'demo-trackx') {
        throw StateError('Seeding requires the local demo-trackx environment.');
      }
      await firebase.auth.signOut();
      addTearDown(firebase.auth.signOut);
      final email =
          'seed-${dataset.name}-${DateTime.now().microsecondsSinceEpoch}@example.test';
      final user = (await firebase.auth.createUserWithEmailAndPassword(
        email: email,
        password: 'trackx-local-seed-only',
      )).user!;
      final setup = FirebaseAccountSetupRepository(firebase.firestore);
      await setup.initialize(
        user.uid,
        ProfileDraft('seed-${dataset.name}', 'Test account'),
      );
      final ledger = FirebaseLedgerRepository(firebase.firestore, user.uid);
      final now = DateTime.now().toUtc();
      var cash = 0;
      var digital = 0;
      var count = 0;

      Future<void> add(
        EntryKind kind,
        WalletKind wallet,
        int paise,
        DateTime date, [
        String note = '',
      ]) async {
        await ledger.commit(
          LedgerIntent(
            operationId: LedgerIntent.newOperationId(),
            kind: kind,
            wallet: wallet,
            amountPaise: paise,
            note: note,
            occurredAt: date,
          ),
        );
        final current = wallet == WalletKind.cash ? cash : digital;
        final updated =
            current +
            (kind == EntryKind.adjustment
                ? paise - current
                : kind == EntryKind.debit
                ? -paise
                : paise);
        if (wallet == WalletKind.cash) {
          cash = updated;
        } else {
          digital = updated;
        }
        count++;
      }

      if (dataset != _Dataset.empty) {
        await add(
          EntryKind.credit,
          WalletKind.cash,
          250000,
          now,
          'Opening cash',
        );
      }
      if (dataset == _Dataset.typical || dataset == _Dataset.large) {
        await add(
          EntryKind.credit,
          WalletKind.digital,
          maxWalletPaise,
          now.subtract(const Duration(days: 440)),
          'Large synthetic credit',
        );
        await add(
          EntryKind.debit,
          WalletKind.digital,
          64500,
          now.subtract(const Duration(days: 32)),
          'Utilities',
        );
        await add(
          EntryKind.debit,
          WalletKind.cash,
          8200,
          now.subtract(const Duration(days: 3)),
          List.filled(maxNoteLength, 'n').join(),
        );
        await add(EntryKind.adjustment, WalletKind.cash, 240000, now);
      }
      final countBeforeStress = count;
      final seedTime = Stopwatch()..start();
      if (dataset == _Dataset.large) {
        for (var index = 0; index < largeRows - countBeforeStress; index++) {
          final pair = index ~/ 2;
          final wallet = pair.isEven ? WalletKind.cash : WalletKind.digital;
          final date = now.subtract(
            Duration(days: pair % 25, seconds: index + 1),
          );
          final credit = index.isEven;
          await add(
            credit ? EntryKind.credit : EntryKind.debit,
            wallet,
            credit ? 100 : 75,
            date,
            credit ? 'Synthetic credit' : 'Synthetic debit',
          );
        }
      }
      seedTime.stop();

      final home = await setup.homeFor(user.uid).load();
      expect(home.balance?.cashPaise, cash);
      expect(home.balance?.digitalPaise, digital);
      LedgerCursor? cursor;
      var fetched = 0;
      var pages = 0;
      final pageTime = Stopwatch()..start();
      do {
        final page = await ledger.fetchPage(after: cursor, limit: 25);
        pages++;
        fetched += page.entries.length;
        cursor = page.next;
      } while (cursor != null);
      pageTime.stop();
      expect(fetched, count);
      if (dataset == _Dataset.large) expect(fetched, largeRows);
      debugPrint(
        'TrackX pagination: ${pageTime.elapsedMilliseconds} ms for $pages requests; additional seed writes ${seedTime.elapsedMilliseconds} ms.',
      );
      // The printed address is synthetic. Its local-only fixture password is in the guide.
      debugPrint('TrackX seeded $count synthetic records for $email');
    },
    skip: selection.isEmpty,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
