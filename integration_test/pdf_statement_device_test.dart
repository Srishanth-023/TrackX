import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:trackx/features/imports/statement_import.dart';
import 'package:trackx/features/ledger/ledger.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android reads a multi-page synthetic PDF and rejects malformed input',
    (tester) async {
      // Start the normal Flutter engine so the native financial-files channel is registered.
      const files = MethodChannel('trackx/financial-files');
      final pdf = pw.Document();
      for (final line in [
        '01/12/2025 09:30 Salary 100.25 CR',
        '02/12/2025 Food 10.01 DR',
      ]) {
        pdf.addPage(pw.Page(build: (_) => pw.Text(line)));
      }
      final Uint8List bytes = await pdf.save();
      final pages = await files.invokeListMethod<String>('extractPdf', {
        'bytes': bytes,
      });
      expect(pages, hasLength(2));
      final preview = const GenericStatementParser().parse(pages!);
      expect(preview.rows, hasLength(2));
      expect(preview.rows.first.kind, EntryKind.credit);
      expect(preview.rows.first.amountPaise, 10025);
      expect(preview.rows.last.kind, EntryKind.debit);
      expect(preview.rows.last.amountPaise, 1001);
      final encrypted = base64Decode(
        'JVBERi0xLjcKJcK1wrYKJSBXcml0dGVuIGJ5IE11UERGIDEuMjguNgoKMSAwIG9iago8PC9UeXBlL0NhdGFsb2cvUGFnZXMgMiAwIFIvSW5mbzw8L1Byb2R1Y2VyPDk5RkY0RDBFNjc3MDZBQTc4QTEyNjBBNDU5ODMzOTg4QjcxQzE3RjNDNzBDODZCMTUwQkNBQUI1NTlEMUM4NzU+Pj4+PgplbmRvYmoKCjIgMCBvYmoKPDwvVHlwZS9QYWdlcy9Db3VudCAxL0tpZHNbNCAwIFJdPj4KZW5kb2JqCgozIDAgb2JqCjw8L0ZvbnQ8PC9oZWx2IDUgMCBSPj4+PgplbmRvYmoKCjQgMCBvYmoKPDwvVHlwZS9QYWdlL01lZGlhQm94WzAgMCA1OTUgODQyXS9Sb3RhdGUgMC9SZXNvdXJjZXMgMyAwIFIvUGFyZW50IDIgMCBSL0NvbnRlbnRzWzYgMCBSXT4+CmVuZG9iagoKNSAwIG9iago8PC9UeXBlL0ZvbnQvU3VidHlwZS9UeXBlMS9CYXNlRm9udC9IZWx2ZXRpY2EvRW5jb2RpbmcvV2luQW5zaUVuY29kaW5nPj4KZW5kb2JqCgo2IDAgb2JqCjw8L0xlbmd0aCAxMjgvRmlsdGVyL0ZsYXRlRGVjb2RlPj4Kc3RyZWFtCohK4h3ZYh3S8rqrK9Iitz1hJ+1vdVR33YvzELnO6DAC87mGs6ALQ8iAQvtGIQGJM0gWj5Smi6itKm0R0j/Qo679Lr7xWBugubVNuVTbWpRYRqnDzXpqAV1E/lJ/SJFvPRPcSzdpi3U5TmcSO5DlcX+O4K+d388D2eD92w5fM14XCmVuZHN0cmVhbQplbmRvYmoKCnhyZWYKMCA3CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDA0MiAwMDAwMCBuIAowMDAwMDAwMTcyIDAwMDAwIG4gCjAwMDAwMDAyMjQgMDAwMDAgbiAKMDAwMDAwMDI2NSAwMDAwMCBuIAowMDAwMDAwMzcyIDAwMDAwIG4gCjAwMDAwMDA0NjEgMDAwMDAgbiAKCnRyYWlsZXIKPDwvU2l6ZSA3L1Jvb3QgMSAwIFIvSURbPDQwMjlDMkI4QzNCQTUyQzI5NDdDQzI4OTY0NjFDMzg3PjxGRDVGRjNGNTE4NDVFRTBBMDRDNUZDNTRDNkZEOTQ3OT5dL0VuY3J5cHQ8PC9GaWx0ZXIvU3RhbmRhcmQvUiA2L1YgNS9MZW5ndGggMjU2L1AgLTQvRW5jcnlwdE1ldGFkYXRhIHRydWUvU3RtRi9TdGRDRi9TdHJGL1N0ZENGL0NGPDwvU3RkQ0Y8PC9BdXRoRXZlbnQvRG9jT3Blbi9DRk0vQUVTVjMvTGVuZ3RoIDMyPj4+Pi9PPDUwNjkwMkUzM0E4OTg4RkRGMzkwRkE0RDI1MTVERjE2RjU3NDc0NUFCQzA2RTA4MEY4RURBOUMyRTZCMUY2QTdBRTAzOTUwNDczQzQ3MzM0QjhBRTQyNjNDMjkwNzY5Nj4vVTxEQzczMTM5QTU3N0ZFMkI5OEYwRUU1RDlFRkU1NjAyMDZBNjYzQUZFOTMzMjhGOTRBMEREQjNCMkJFRDZCMUU5MUJBQThENEZENUUxRURERjIwNzIyRkFFNTJBNzA2QTE+L09FPDUxMTZFQjRBQjAyNEUyN0VBRkFGM0M0NUQwMURBNzI0MDU0MDk4NTgzNDE3MEZEQkQ1RkY5NDAzMDZCMDlGRjc+L1VFPDE1M0E5MEM1QjFGNDAzQTREODc1NTI4RDk5NTAwRDc0RUQ5MDkyMTI5MDY3RTUzN0FFN0M3RjhFNDNEODJFQzc+L1Blcm1zPDQyN0Y1QTgwMjRCQjZEQjc4RjU4MzdEOTI4RDA5N0YxPj4+Pj4Kc3RhcnR4cmVmCjY1OAolJUVPRgo=',
      );
      await expectLater(
        files.invokeMethod('extractPdf', {'bytes': encrypted}),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'pdf-password',
          ),
        ),
      );
      final unlocked = await files.invokeListMethod<String>('extractPdf', {
        'bytes': encrypted,
        'password': 'synthetic-password',
      });
      expect(
        const GenericStatementParser().parse(unlocked!).rows.single.amountPaise,
        1000,
      );
      await expectLater(
        files.invokeMethod('extractPdf', {
          'bytes': Uint8List.fromList([1, 2, 3]),
        }),
        throwsA(isA<PlatformException>()),
      );
    },
  );
}
