import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../ledger/ledger.dart';

typedef PdfReportRow = ({
  DateTime date,
  EntryKind kind,
  String category,
  String wallet,
  String note,
  int amount,
  bool reversed,
});

class PdfReportData {
  const PdfReportData({
    required this.rows,
    required this.period,
    required this.filters,
    required this.generatedAt,
    required this.logo,
    required this.font,
    required this.fallbackFonts,
  });

  final List<PdfReportRow> rows;
  final String period;
  final String filters;
  final DateTime generatedAt;
  final Uint8List logo;
  final ByteData font;
  final List<ByteData> fallbackFonts;

  int total(EntryKind kind) => rows
      .where((row) => row.kind == kind && !row.reversed)
      .fold(0, (sum, row) => sum + row.amount.abs());

  int get credit => total(EntryKind.credit);
  int get debit => total(EntryKind.debit);
  int get net => credit - debit;

  Map<String, int> get spending {
    final categories = <String, int>{};
    for (final row in rows) {
      if (row.kind == EntryKind.debit && !row.reversed) {
        categories.update(
          row.category,
          (value) => value + row.amount.abs(),
          ifAbsent: () => row.amount.abs(),
        );
      }
    }
    return categories;
  }
}

const _ink = PdfColor.fromInt(0xff161b28);
const _brand = PdfColor.fromInt(0xff4438b9);
const _muted = PdfColor.fromInt(0xff5f6876);
const _line = PdfColor.fromInt(0xffdce0e8);
const _pale = PdfColor.fromInt(0xfff4f3fa);

Future<Uint8List> generateTransactionPdf(PdfReportData data) async {
  final font = pw.Font.ttf(data.font);
  final fallback = data.fallbackFonts.map(pw.Font.ttf).toList();
  final logo = pw.MemoryImage(data.logo);
  final document = pw.Document(
    title: 'TrackX transaction report',
    author: 'TrackX',
    theme: pw.ThemeData.withFont(
      base: font,
      bold: font,
      fontFallback: fallback,
    ),
  );
  final spending = data.spending.entries.toList()
    ..sort((left, right) => right.value.compareTo(left.value));
  final wallets = <String, (int, int)>{};
  for (final row in data.rows) {
    if (row.reversed) continue;
    final old = wallets[row.wallet] ?? (0, 0);
    if (row.kind == EntryKind.credit) {
      wallets[row.wallet] = (old.$1 + row.amount.abs(), old.$2);
    } else if (row.kind == EntryKind.debit) {
      wallets[row.wallet] = (old.$1, old.$2 + row.amount.abs());
    }
  }
  pw.Widget caption(String text) =>
      pw.Text(text, style: const pw.TextStyle(fontSize: 9, color: _muted));
  pw.Widget heading(String title) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 15, bottom: 7),
    child: pw.Text(
      title,
      style: const pw.TextStyle(fontSize: 13, color: _brand),
    ),
  );
  pw.Widget metric(String title, int amount) => pw.Expanded(
    child: pw.Container(
      padding: const pw.EdgeInsets.all(11),
      decoration: pw.BoxDecoration(
        color: _pale,
        borderRadius: pw.BorderRadius.circular(5),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          caption(title),
          pw.SizedBox(height: 4),
          pw.Text(
            formatRupees(amount),
            style: const pw.TextStyle(fontSize: 15, color: _ink),
          ),
        ],
      ),
    ),
  );
  pw.Widget bar(String label, int value, int maximum, PdfColor color) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Row(
          children: [
            pw.SizedBox(width: 122, child: caption(label)),
            pw.Expanded(
              child: pw.Stack(
                children: [
                  pw.Container(width: 270, height: 7, color: _line),
                  pw.Container(
                    width: maximum == 0 ? 0 : 270 * value / maximum,
                    height: 7,
                    color: color,
                  ),
                ],
              ),
            ),
            pw.SizedBox(
              width: 105,
              child: pw.Text(
                formatRupees(value),
                textAlign: pw.TextAlign.right,
                style: const pw.TextStyle(fontSize: 9),
              ),
            ),
          ],
        ),
      );
  pw.Table table(
    List<String> headers,
    List<List<String>> rows,
    Map<int, pw.TableColumnWidth> widths,
    Set<int> amounts,
  ) => pw.TableHelper.fromTextArray(
    headers: headers,
    data: rows,
    headerAlignment: pw.Alignment.centerLeft,
    headerAlignments: {
      for (final index in amounts) index: pw.Alignment.centerRight,
    },
    cellAlignments: {for (final index in amounts) index: pw.Alignment.topRight},
    headerStyle: const pw.TextStyle(color: PdfColors.white, fontSize: 8.5),
    cellStyle: const pw.TextStyle(color: _ink, fontSize: 8.5),
    headerDecoration: const pw.BoxDecoration(color: _brand),
    oddRowDecoration: const pw.BoxDecoration(color: _pale),
    cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 6),
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: _line, width: .4),
    ),
    columnWidths: widths,
  );

  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(32, 30, 32, 30),
      maxPages: 2000,
      header: (context) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 12),
        padding: const pw.EdgeInsets.only(bottom: 9),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: _line)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Row(
              children: [
                pw.Image(logo, width: 27, height: 27, fit: pw.BoxFit.contain),
                pw.SizedBox(width: 7),
                pw.Text(
                  'TrackX',
                  style: const pw.TextStyle(fontSize: 18, color: _brand),
                ),
              ],
            ),
            caption('PERSONAL FINANCE  /  INR'),
          ],
        ),
      ),
      footer: (context) => pw.Container(
        padding: const pw.EdgeInsets.only(top: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: _line)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            caption('TrackX  |  Private financial report'),
            caption('Page ${context.pageNumber} of ${context.pagesCount}'),
          ],
        ),
      ),
      build: (context) => [
        pw.Text(
          'Transaction report',
          style: const pw.TextStyle(fontSize: 24, color: _ink),
        ),
        pw.SizedBox(height: 5),
        pw.Text(
          data.period,
          style: const pw.TextStyle(fontSize: 12, color: _brand),
        ),
        caption(
          'Generated ${reportingDateLabel(data.generatedAt)} at ${reportingClock(data.generatedAt)} IST',
        ),
        pw.SizedBox(height: 5),
        caption(data.filters),
        heading('Financial summary'),
        pw.Row(
          children: [
            metric('Total credit', data.credit),
            pw.SizedBox(width: 7),
            metric('Total debit', data.debit),
            pw.SizedBox(width: 7),
            metric('Net cash flow', data.net),
          ],
        ),
        pw.SizedBox(height: 8),
        caption(
          'External cash flow excludes transfers, adjustments, debt, repayments and both sides of reversed transactions. All matching records appear below.',
        ),
        heading('Income and expenditure'),
        bar(
          'Credit',
          data.credit,
          data.credit > data.debit ? data.credit : data.debit,
          _brand,
        ),
        bar(
          'Debit',
          data.debit,
          data.credit > data.debit ? data.credit : data.debit,
          _muted,
        ),
        if (spending.isNotEmpty) ...[
          heading('Spending by category'),
          for (final item in spending.take(5))
            bar(item.key, item.value, data.debit, _brand),
          if (spending.length > 5)
            bar(
              'Other categories',
              spending.skip(5).fold(0, (sum, item) => sum + item.value),
              data.debit,
              _muted,
            ),
        ],
        if (wallets.isNotEmpty) ...[
          heading('Wallet cash flow'),
          table(
            ['Wallet', 'Credit', 'Debit'],
            [
              for (final item in wallets.entries)
                [
                  item.key,
                  formatRupees(item.value.$1),
                  formatRupees(item.value.$2),
                ],
            ],
            {
              0: const pw.FlexColumnWidth(3),
              1: const pw.FlexColumnWidth(2),
              2: const pw.FlexColumnWidth(2),
            },
            {1, 2},
          ),
        ],
        heading('Transaction details  |  ${data.rows.length} records'),
        if (data.rows.isEmpty)
          pw.Container(
            padding: const pw.EdgeInsets.all(16),
            color: _pale,
            child: caption('No transactions match the selected filters.'),
          )
        else
          table(
            [
              'Date / IST',
              'Type',
              'Category',
              'Wallet',
              'Description',
              'Amount',
            ],
            [
              for (final row in data.rows)
                [
                  '${reportingDateLabel(row.date)}\n${reportingClock(row.date)}',
                  '${row.kind.label}${row.reversed ? " (reversed)" : ""}',
                  row.category,
                  row.wallet,
                  row.note,
                  formatRupees(row.amount),
                ],
            ],
            {
              0: const pw.FlexColumnWidth(1.35),
              1: const pw.FlexColumnWidth(1.25),
              2: const pw.FlexColumnWidth(1.2),
              3: const pw.FlexColumnWidth(1.5),
              4: const pw.FlexColumnWidth(2.4),
              5: const pw.FlexColumnWidth(1.55),
            },
            {5},
          ),
      ],
    ),
  );
  return document.save();
}
