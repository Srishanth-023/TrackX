import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../ledger/ledger.dart';
import 'financial_export.dart';

enum _Period {
  all('Complete history'),
  month('Current month'),
  year('Current year'),
  custom('Custom date range');

  const _Period(this.label);
  final String label;
}

class FinancialExportPage extends StatefulWidget {
  const FinancialExportPage({
    super.key,
    required this.source,
    required this.appVersion,
  });

  final FinancialExport source;
  final String appVersion;

  @override
  State<FinancialExportPage> createState() => _FinancialExportPageState();
}

class _FinancialExportPageState extends State<FinancialExportPage> {
  static const _files = MethodChannel('trackx/financial-files');
  _Period _period = _Period.all;
  DateTimeRange? _custom;
  EntryKind? _kind;
  String _format = 'csv';
  String? _status;
  bool _busy = false;
  late final _encryption = _encryptionAvailable();

  Future<bool> _encryptionAvailable() async {
    try {
      return await _files.invokeMethod<bool>('encryptionAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _dates() async {
    final now = reportingTime(DateTime.now());
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _custom,
    );
    if (mounted && value != null) setState(() => _custom = value);
  }

  (DateTime?, DateTime?) _range() {
    final now = reportingTime(DateTime.now());
    switch (_period) {
      case _Period.all:
        return (null, null);
      case _Period.month:
        return (
          reportingDate(now.year, now.month, 1),
          reportingDate(now.year, now.month + 1, 1),
        );
      case _Period.year:
        return (
          reportingDate(now.year, 1, 1),
          reportingDate(now.year + 1, 1, 1),
        );
      case _Period.custom:
        final selected = _custom;
        if (selected == null) {
          throw const ExportFailure('Choose an export date range.');
        }
        return (
          reportingDate(
            selected.start.year,
            selected.start.month,
            selected.start.day,
          ),
          reportingDate(
            selected.end.year,
            selected.end.month,
            selected.end.day + 1,
          ),
        );
    }
  }

  Future<bool> _save(Uint8List bytes, String format) async {
    widget.source.checkAccount();
    if (!mounted) return false;
    final selected = await _files.invokeMethod<bool>('chooseDestination', {
      'format': format,
    });
    if (selected != true) return false;
    try {
      widget.source.checkAccount();
      if (!mounted) return false;
      return await _files.invokeMethod<bool>('writeSelected', {
            'bytes': bytes,
          }) ??
          false;
    } finally {
      await _files.invokeMethod<void>('discardDestination');
    }
  }

  Future<Uint8List> _crypt(
    String method,
    Uint8List bytes,
    String password,
  ) async =>
      (await _files.invokeMethod<Uint8List>(method, {
        'bytes': bytes,
        'password': password,
      })) ??
      (throw const ExportFailure('The encrypted file could not be verified.'));

  Future<void> _run(Future<String?> Function() task) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final status = await task();
      if (mounted) setState(() => _status = status);
    } on ExportFailure catch (failure) {
      if (mounted) setState(() => _status = failure.message);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _status =
              error.message ?? 'Android could not complete the file operation.',
        );
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _status = 'TrackX couldn’t verify the export. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _report() async {
    final (from, to) = _range();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save an unencrypted report?'),
        content: const Text(
          'This file includes financial amounts and notes. Choose a destination you trust.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return null;
    final bytes = await widget.source.report(
      csv: _format == 'csv',
      appVersion: widget.appVersion,
      start: from,
      end: to,
      kind: _kind,
    );
    return await _save(bytes, _format) ? 'Report saved and verified.' : null;
  }

  Future<String?> _backup() async {
    final passphrase = await showDialog<String>(
      context: context,
      builder: (_) => const _PassphraseDialog(create: true),
    );
    if (passphrase == null || !mounted) return null;
    final plain = await widget.source.backup(widget.appVersion);
    final encrypted = await _crypt('seal', plain, passphrase);
    final verified = await _crypt('unseal', encrypted, passphrase);
    if (!listEquals(plain, verified)) {
      throw const ExportFailure('TrackX couldn’t verify the encrypted backup.');
    }
    return await _save(encrypted, 'txbk')
        ? 'Encrypted backup saved and verified.'
        : null;
  }

  Future<String?> _inspect() async {
    widget.source.checkAccount();
    final bytes = await _files.invokeMethod<Uint8List>('chooseBackup');
    if (bytes == null || !mounted) return null;
    widget.source.checkAccount();
    final passphrase = await showDialog<String>(
      context: context,
      builder: (_) => const _PassphraseDialog(create: false),
    );
    if (passphrase == null || !mounted) return null;
    final plain = await _crypt('unseal', bytes, passphrase);
    widget.source.checkAccount();
    final info = inspectBackup(plain, widget.source.identity);
    if (!mounted) return null;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Verified backup'),
        content: Text(
          '${reportingDateLabel(info.exportedAt)} · IST\n'
          '${info.transactions} transactions · ${info.receipts} receipts\n'
          'Cash ${formatRupees(info.cashPaise)}\nDigital ${formatRupees(info.digitalPaise)}\n'
          'Total ${formatRupees(info.cashPaise + info.digitalPaise)}\n\n'
          'Backup inspection is read-only.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
    return null;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Export and backup')),
      body: ListView(
        padding: const EdgeInsets.all(TrackXSpace.gutter),
        children: [
          Text(
            'Transaction report',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'CSV and JSON reports contain unencrypted transaction data.',
          ),
          const SizedBox(height: TrackXSpace.l),
          DropdownButtonFormField<_Period>(
            initialValue: _period,
            decoration: const InputDecoration(labelText: 'Period'),
            items: [
              for (final period in _Period.values)
                DropdownMenuItem(value: period, child: Text(period.label)),
            ],
            onChanged: _busy ? null : (v) => setState(() => _period = v!),
          ),
          if (_period == _Period.custom)
            TextButton(
              onPressed: _busy ? null : _dates,
              child: Text(switch (_custom) {
                final range? =>
                  '${range.start.day}/${range.start.month}/${range.start.year} – ${range.end.day}/${range.end.month}/${range.end.year} · IST',
                null => 'Choose date range',
              }),
            ),
          const SizedBox(height: TrackXSpace.m),
          DropdownButtonFormField<EntryKind?>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Transaction type'),
            items: [
              const DropdownMenuItem<EntryKind?>(child: Text('All types')),
              for (final kind in EntryKind.values)
                DropdownMenuItem(value: kind, child: Text(kind.label)),
            ],
            onChanged: _busy ? null : (v) => setState(() => _kind = v),
          ),
          const SizedBox(height: TrackXSpace.m),
          DropdownButtonFormField<String>(
            initialValue: _format,
            decoration: const InputDecoration(labelText: 'File format'),
            items: const [
              DropdownMenuItem(value: 'csv', child: Text('CSV')),
              DropdownMenuItem(value: 'json', child: Text('JSON')),
            ],
            onChanged: _busy ? null : (v) => setState(() => _format = v!),
          ),
          const SizedBox(height: TrackXSpace.m),
          FilledButton.tonal(
            onPressed: _busy ? null : () => _run(_report),
            child: const Text('Save transaction report'),
          ),
          const SizedBox(height: TrackXSpace.xl),
          Text(
            'Encrypted financial backup',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'Includes both wallets, transaction history, and receipts. Keep the passphrase to inspect the backup later.',
          ),
          FutureBuilder<bool>(
            future: _encryption,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox.shrink();
              }
              if (snapshot.data != true) {
                return const Text(
                  'Encrypted backups require Android 8 or newer.',
                );
              }
              return Wrap(
                spacing: TrackXSpace.s,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => _run(_backup),
                    child: const Text('Save encrypted backup'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _run(_inspect),
                    child: const Text('Inspect backup'),
                  ),
                ],
              );
            },
          ),
          if (_busy || _status != null)
            Padding(
              padding: const EdgeInsets.only(top: TrackXSpace.m),
              child: Semantics(
                liveRegion: true,
                child: Text(_busy ? 'Working on financial file...' : _status!),
              ),
            ),
        ],
      ),
    ),
  );
}

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.create});
  final bool create;

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _form = GlobalKey<FormState>();
  final _primary = TextEditingController();
  final _confirm = TextEditingController();

  @override
  void dispose() {
    _primary.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String? Function(String?) validate,
  ) => TextFormField(
    controller: controller,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
    validator: validate,
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.create ? 'Set backup passphrase' : 'Open encrypted backup',
    ),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field(
            _primary,
            'Passphrase',
            (value) => (value?.length ?? 0) < 12 || (value?.length ?? 0) > 128
                ? 'Enter 12 to 128 characters.'
                : null,
          ),
          if (widget.create)
            _field(
              _confirm,
              'Confirm passphrase',
              (value) => value == _primary.text ? null : 'Passphrases differ.',
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, _primary.text);
          }
        },
        child: const Text('Continue'),
      ),
    ],
  );
}
