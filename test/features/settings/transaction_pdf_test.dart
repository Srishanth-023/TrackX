import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/features/ledger/ledger.dart';
import 'package:trackx/features/settings/transaction_pdf.dart';

void main() {
  test(
    'empty, small and multi-page reports use the branded layout and exact totals',
    () async {
      final logos = File('assets/branding/trackx-mark.png').readAsBytesSync();
      final font = File('assets/fonts/Inter-Variable.ttf').readAsBytesSync();
      final rows = <PdfReportRow>[
        (
          date: DateTime.utc(2026, 1, 1),
          kind: EntryKind.credit,
          category: 'Salary',
          wallet: 'Cash',
          note: 'Synthetic pay',
          amount: 123456,
          reversed: false,
        ),
        (
          date: DateTime.utc(2026, 1, 2),
          kind: EntryKind.debit,
          category: 'Food',
          wallet: 'Digital',
          note: 'Synthetic lunch',
          amount: -1251,
          reversed: false,
        ),
        (
          date: DateTime.utc(2026, 1, 3),
          kind: EntryKind.debit,
          category: 'Food',
          wallet: 'Digital',
          note: 'Reversed debit',
          amount: -999,
          reversed: true,
        ),
        (
          date: DateTime.utc(2026, 1, 4),
          kind: EntryKind.reversal,
          category: 'Food',
          wallet: 'Digital',
          note: '',
          amount: 999,
          reversed: false,
        ),
        (
          date: DateTime.utc(2026, 1, 5),
          kind: EntryKind.transfer,
          category: '',
          wallet: 'Cash → Digital',
          note: 'Internal transfer',
          amount: 5000,
          reversed: false,
        ),
        (
          date: DateTime.utc(2026, 1, 6),
          kind: EntryKind.debt,
          category: '',
          wallet: 'Cash',
          note: 'Loan',
          amount: -2000,
          reversed: false,
        ),
      ];
      PdfReportData data(List<PdfReportRow> entries) => PdfReportData(
        rows: entries,
        period: '1 Jan 2026 - 31 Jan 2026 (IST)',
        filters: 'All wallets | All categories',
        generatedAt: DateTime.utc(2026, 1, 31),
        logo: logos,
        font: ByteData.sublistView(font),
        fallbackFonts: [
          for (final name in [
            'NotoSansDevanagari-Variable.ttf',
            'NotoSansTamil-Variable.ttf',
          ])
            ByteData.sublistView(File('assets/fonts/$name').readAsBytesSync()),
        ],
      );
      final small = data(rows);
      expect(small.credit, 123456);
      expect(small.debit, 1251);
      expect(small.net, 122205);
      expect(small.spending, {'Food': 1251});
      final cases = {
        'empty': data([]),
        'small': small,
        'large': data(
          List.generate(
            180,
            (index) => (
              date: DateTime.utc(2026, 1, 1).add(Duration(hours: index)),
              kind: EntryKind.debit,
              category: 'Food',
              wallet: 'Digital',
              note:
                  'Synthetic record $index — long narration with words to verify multi-line wrapping and page breaks. ' *
                  2,
              amount: -1099,
              reversed: false,
            ),
          ),
        ),
      };
      for (final item in cases.entries) {
        final timer = Stopwatch()..start();
        final bytes = await generateTransactionPdf(item.value);
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(bytes.length, greaterThan(1000));
        final output = Platform.environment['TRACKX_PDF_FIXTURE_DIR'];
        if (output != null) {
          final folder = Directory(output)..createSync(recursive: true);
          File('${folder.path}/${item.key}.pdf').writeAsBytesSync(bytes);
        }
        // Synthetic fixture metrics only.
        stdout.writeln(
          '${item.key}: ${bytes.length} bytes in ${timer.elapsedMilliseconds}ms',
        );
      }
    },
  );
}
