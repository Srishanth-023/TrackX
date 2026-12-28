import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../reporting_time.dart';
import 'e2ee_crypto.dart';

class RecoveryKitData {
  const RecoveryKitData({
    required this.recoveryKeyFormatted,
    required this.recoveryKeyId,
    required this.accountEmail,
    required this.uid,
    required this.generatedAt,
    required this.logo,
    required this.font,
  });

  final String recoveryKeyFormatted;
  final String recoveryKeyId;
  final String? accountEmail;
  final String uid;
  final DateTime generatedAt;
  final Uint8List logo;
  final ByteData font;
}

Future<RecoveryKitData> loadRecoveryKitAssets({
  required String recoveryKeyFormatted,
  required String recoveryKeyId,
  required String? accountEmail,
  required String uid,
}) async {
  final logo = (await rootBundle.load(
    'assets/branding/trackx-mark.png',
  )).buffer.asUint8List();
  final font = await rootBundle.load('assets/fonts/Inter-Variable.ttf');
  return RecoveryKitData(
    recoveryKeyFormatted: recoveryKeyFormatted,
    recoveryKeyId: recoveryKeyId,
    accountEmail: accountEmail,
    uid: uid,
    generatedAt: DateTime.now().toUtc(),
    logo: logo,
    font: font,
  );
}

const _ink = PdfColor.fromInt(0xff161b28);
const _brand = PdfColor.fromInt(0xff4438b9);
const _muted = PdfColor.fromInt(0xff5f6876);
const _line = PdfColor.fromInt(0xffdce0e8);
const _pale = PdfColor.fromInt(0xfff4f3fa);
const _danger = PdfColor.fromInt(0xffb42335);

Future<Uint8List> generateRecoveryKitPdf(RecoveryKitData data) async {
  final groups = RecoveryKeyCodec.groups(data.recoveryKeyFormatted);
  final font = pw.Font.ttf(data.font);
  final logo = pw.MemoryImage(data.logo);
  final doc = pw.Document(
    title: 'TrackX Encryption Recovery Kit',
    author: 'TrackX',
    theme: pw.ThemeData.withFont(base: font, bold: font),
  );

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            children: [
              pw.Image(logo, width: 32, height: 32),
              pw.SizedBox(width: 10),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'TrackX Encryption Recovery Kit',
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: _brand,
                    ),
                  ),
                  pw.Text(
                    'Zero-Knowledge Offline Recovery Document · Keep Private & Offline',
                    style: const pw.TextStyle(fontSize: 9, color: _muted),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 16),
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: _pale,
              borderRadius: pw.BorderRadius.circular(8),
              border: pw.Border.all(color: _brand, width: 0.8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'IMPORTANT ZERO-KNOWLEDGE NOTICE',
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    color: _danger,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'TrackX cannot recover your encrypted financial data if you lose access to all authorized devices and your recovery information. This document never leaves your device unless you choose to save or print it.',
                  style: const pw.TextStyle(fontSize: 9.5, color: _ink),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 18),
          pw.Text(
            'Account Details',
            style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: _brand,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              borderRadius: pw.BorderRadius.circular(6),
              border: pw.Border.all(color: _line),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (data.accountEmail != null && data.accountEmail!.isNotEmpty)
                  pw.Text(
                    'Email: ${data.accountEmail}',
                    style: const pw.TextStyle(fontSize: 10, color: _ink),
                  ),
                pw.Text(
                  'Account UID: ${data.uid}',
                  style: const pw.TextStyle(fontSize: 10, color: _ink),
                ),
                pw.Text(
                  'Recovery Key ID: ${data.recoveryKeyId}',
                  style: const pw.TextStyle(fontSize: 10, color: _ink),
                ),
                pw.Text(
                  'Generated: ${reportingDateLabel(data.generatedAt)} (IST)',
                  style: const pw.TextStyle(fontSize: 9, color: _muted),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 20),
          pw.Text(
            '256-Bit Recovery Key (14 Groups)',
            style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: _brand,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              borderRadius: pw.BorderRadius.circular(8),
              border: pw.Border.all(color: _line, width: 1.2),
            ),
            child: pw.Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (var i = 0; i < groups.length; i++)
                  pw.Container(
                    width: 95,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: pw.BoxDecoration(
                      color: _pale,
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Text(
                      '${(i + 1).toString().padLeft(2, '0')}. ${groups[i]}',
                      style: pw.TextStyle(
                        fontSize: 10.5,
                        fontWeight: pw.FontWeight.bold,
                        color: _ink,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          pw.SizedBox(height: 20),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.BarcodeWidget(
                barcode: pw.Barcode.qrCode(),
                data: data.recoveryKeyFormatted,
                width: 96,
                height: 96,
              ),
              pw.SizedBox(width: 16),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'How to use this Recovery Kit',
                      style: pw.TextStyle(
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                        color: _ink,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'When signing into TrackX on a new phone or after reinstalling, enter the 14 recovery groups above to unlock your encrypted wallets, transactions, debts, categories, and reminders.\n'
                      'Do not upload this PDF to public storage or share it with anyone. Anyone holding this Recovery Key and your account password can decrypt your financial history.',
                      style: const pw.TextStyle(fontSize: 9.5, color: _muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  return doc.save();
}

/// Generates an A4 Recovery Kit PDF for [formattedKey] and saves it via TrackX's
/// native file-destination channel (`trackx/files`). Returns `true` if written.
Future<bool> saveRecoveryKitPdfToDevice({
  required String uid,
  required String? email,
  required String formattedKey,
}) async {
  final entropy = RecoveryKeyCodec.decode(formattedKey);
  String keyId;
  try {
    keyId = await E2eeCryptoEngine().deriveRecoveryKeyId(
      recoveryEntropy: entropy,
      uid: uid,
    );
  } finally {
    zeroBytes(entropy);
  }
  final assets = await loadRecoveryKitAssets(
    recoveryKeyFormatted: formattedKey,
    recoveryKeyId: keyId,
    accountEmail: email,
    uid: uid,
  );
  final pdfBytes = await generateRecoveryKitPdf(assets);
  const files = MethodChannel('trackx/financial-files');
  final chosen = await files.invokeMethod<bool>('chooseDestination', {
    'format': 'pdf',
    'basename': 'recovery-kit',
  });
  if (chosen != true) return false;
  return await files.invokeMethod<bool>('writeSelected', {'bytes': pdfBytes}) ==
      true;
}
