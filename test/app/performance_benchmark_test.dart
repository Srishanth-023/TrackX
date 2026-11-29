import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/reporting_time.dart';
import 'package:trackx/data/mock_workspace.dart';
import 'package:trackx/features/analytics/cash_flow.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/onboarding/account_setup.dart';

class _InMemoryMockStorage implements MockStorage {
  String? payload;
  int writes = 0;

  @override
  Future<String> digest(String password, String salt) async =>
      '$salt:$password';

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String payload) async {
    writes++;
    this.payload = payload;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'benchmark reportingZone, analytics aggregation, and MockWorkspace',
    () async {
      final tzWatch = Stopwatch()..start();
      final now = reportingTime(DateTime.utc(2026, 11, 29, 8, 0));
      tzWatch.stop();

      final window = reportWindow(ReportPeriod.general, now);
      final entries5000 = List<LedgerEntry>.generate(5000, (index) {
        final kind = index % 10 == 0
            ? EntryKind.transfer
            : index.isEven
            ? EntryKind.credit
            : EntryKind.debit;
        return LedgerEntry(
          id: index.toRadixString(16).padLeft(32, '0'),
          kind: kind,
          wallet: index.isEven ? WalletKind.cash : WalletKind.digital,
          destination: kind == EntryKind.transfer
              ? (index.isEven ? WalletKind.digital : WalletKind.cash)
              : null,
          amountPaise: 150 + (index % 500),
          note: 'Item $index',
          occurredAt: window.start.add(Duration(minutes: index * 8)),
          revision: 0,
          adjustmentDirection: 0,
        );
      });

      final aggWatch = Stopwatch()..start();
      final report = summarize(ReportPeriod.general, window, entries5000);
      final trend = balanceTrend(report, currentTotalPaise: 500000, now: now);
      aggWatch.stop();
      expect(report.buckets, hasLength(30));
      expect(trend, isNotEmpty);

      final storage = _InMemoryMockStorage();
      final workspace = await MockWorkspace.open(storage);
      final uid = await workspace.createAccount(
        'bench@example.test',
        'benchpass123',
      );
      await workspace.initialize(uid, ProfileDraft('bench', 'Bench'));
      final ledger = workspace.ledgerFor(uid);

      final writeWatch = Stopwatch()..start();
      await ledger.commit(
        LedgerIntent(
          operationId: 'a'.padLeft(32, '0'),
          kind: EntryKind.credit,
          wallet: WalletKind.cash,
          amountPaise: 500000,
          note: 'Opening cash',
          occurredAt: now.subtract(const Duration(days: 2)),
        ),
      );
      await ledger.commit(
        LedgerIntent(
          operationId: 'b'.padLeft(32, '0'),
          kind: EntryKind.credit,
          wallet: WalletKind.digital,
          amountPaise: 500000,
          note: 'Opening digital',
          occurredAt: now.subtract(const Duration(days: 2)),
        ),
      );
      for (var i = 0; i < 400; i++) {
        await ledger.commit(
          LedgerIntent(
            operationId: (i + 100).toRadixString(16).padLeft(32, '0'),
            kind: i.isEven ? EntryKind.credit : EntryKind.debit,
            wallet: i % 4 < 2 ? WalletKind.cash : WalletKind.digital,
            amountPaise: i.isEven ? 500 : 200,
            note: 'Bench entry $i',
            occurredAt: now.subtract(Duration(minutes: i)),
          ),
        );
      }
      writeWatch.stop();

      final readWatch = Stopwatch()..start();
      LedgerCursor? cursor;
      var count = 0;
      var pages = 0;
      do {
        final page = await ledger.fetchPage(after: cursor, limit: 25);
        pages++;
        count += page.entries.length;
        cursor = page.next;
      } while (cursor != null);
      readWatch.stop();

      expect(count, 402);
      debugPrint(
        'BENCHMARK tz_us=${tzWatch.elapsedMicroseconds} '
        'agg5k_us=${aggWatch.elapsedMicroseconds} '
        'mock402_write_ms=${writeWatch.elapsedMilliseconds} '
        'mock402_page_us=${readWatch.elapsedMicroseconds} '
        'pages=$pages payload_bytes=${utf8.encode(storage.payload!).length}',
      );
    },
  );
}
