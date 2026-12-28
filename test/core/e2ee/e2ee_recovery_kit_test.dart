import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/e2ee/e2ee_crypto.dart';
import 'package:trackx/core/e2ee/e2ee_recovery_kit.dart';

void main() {
  test('generates printable A4 Recovery Kit PDF starting with %PDF-', () async {
    final logo = File('assets/branding/trackx-mark.png').readAsBytesSync();
    final fontBytes = File('assets/fonts/Inter-Variable.ttf').readAsBytesSync();
    final recoveryKey = RecoveryKeyCodec.generateFormatted(Random(123));

    final pdfBytes = await generateRecoveryKitPdf(
      RecoveryKitData(
        recoveryKeyFormatted: recoveryKey,
        recoveryKeyId: '0123456789abcdef',
        accountEmail: 'user@example.test',
        uid: 'uid_test_1',
        generatedAt: DateTime.utc(2026, 12, 28, 6, 30),
        logo: logo,
        font: fontBytes.buffer.asByteData(),
      ),
    );

    expect(pdfBytes.length, greaterThan(2000));
    expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
  });
}
