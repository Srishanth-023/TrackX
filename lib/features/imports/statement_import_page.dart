import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../categories/categories.dart';
import '../home/home_view_model.dart';
import '../ledger/ledger.dart';
import 'statement_import.dart';

StatementPreview _parse(List<String> pages) =>
    GenericStatementParser().parse(pages);

class StatementImportPage extends StatefulWidget {
  const StatementImportPage({
    super.key,
    required this.ledger,
    required this.wallets,
    required this.categories,
    required this.isCurrent,
    required this.onPending,
  });
  final LedgerRepository ledger;
  final WalletBalance wallets;
  final List<TransactionCategory> categories;
  final bool Function() isCurrent;
  final ValueChanged<LedgerIntent?> onPending;
  @override
  State<StatementImportPage> createState() => _StatementImportPageState();
}

class _StatementImportPageState extends State<StatementImportPage> {
  static const _files = MethodChannel('trackx/financial-files');
  StatementPreview? _preview;
  final _approved = <String, LedgerIntent>{};
  String? _wallet;
  String? _status;
  bool _busy = false;
  bool _finished = false;
  bool _changed = false;

  Future<void> _choose() async {
    setState(() {
      _busy = true;
      _status = 'Opening statement…';
      _preview = null;
      _approved.clear();
    });
    try {
      final bytes = await _files.invokeMethod<Uint8List>('choosePdf');
      if (bytes == null || !mounted) {
        if (mounted) setState(() => _status = null);
        return;
      }
      List<String>? pages;
      String? password;
      while (pages == null && mounted) {
        try {
          setState(() => _status = 'Extracting text privately on this device…');
          pages =
              (await _files.invokeListMethod<String>('extractPdf', {
                'bytes': bytes,
                'password': ?password,
              })) ??
              [];
        } on PlatformException catch (error) {
          if (error.code != 'pdf-password' || !mounted) rethrow;
          password = await showDialog<String>(
            context: context,
            builder: (_) => const _StatementPasswordDialog(),
          );
          if (password == null) {
            if (mounted) {
              setState(() => _status = 'Statement opening cancelled.');
            }
            return;
          }
        }
      }
      if (!mounted || pages == null) return;
      final result = await compute(_parse, pages);
      if (!mounted) return;
      setState(() {
        _preview = result;
        _status =
            '${result.rows.length} candidates. ${result.duplicateRows} identical rows skipped.';
      });
    } on StatementFailure catch (error) {
      if (mounted) setState(() => _status = error.message);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _status = error.message ?? 'The PDF could not be opened.',
        );
      }
    } on Exception {
      if (mounted) {
        setState(
          () => _status =
              'Unable to read this statement. Select a supported PDF.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(StatementRow row) async {
    final wallet = _wallet;
    if (wallet == null) return;
    final reviewed = await showDialog<LedgerIntent>(
      context: context,
      builder: (_) => _ReviewRow(
        row: row,
        wallet: wallet,
        categories: widget.categories,
        previous: _approved[row.id],
      ),
    );
    if (reviewed == null || !mounted) return;
    setState(() => _approved[row.id] = reviewed);
  }

  Future<void> _confirm() async {
    final intents = _approved.values.toList();
    if (intents.isEmpty || _busy || _finished) return;
    setState(() {
      _busy = true;
      _status = 'Checking for matching transactions in your ledger…';
    });
    try {
      final importer = StatementImporter(widget.ledger);
      final duplicates = await importer.duplicates(intents);
      if (!mounted || !widget.isCurrent()) return;
      final eligible = intents
          .where((intent) => !duplicates.contains(intent.operationId))
          .toList();
      if (eligible.isEmpty) {
        setState(
          () => _status =
              'All reviewed rows match existing transactions. Nothing imported.',
        );
        return;
      }
      final credits = eligible
          .where((i) => i.kind == EntryKind.credit)
          .fold(0, (sum, i) => sum + i.amountPaise);
      final debits = eligible
          .where((i) => i.kind == EntryKind.debit)
          .fold(0, (sum, i) => sum + i.amountPaise);
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm financial import'),
          content: Text(
            '${eligible.length} reviewed transactions will change ${widget.wallets.nameFor(_wallet!)}.\n'
            'Credits ${formatRupees(credits)}\nDebits ${formatRupees(debits)}\n'
            '${duplicates.length} potential duplicates will be skipped.\n\n'
            'Only import transactions missing from TrackX. Internal transfers and opening balances require separate wallet actions. '
            'The app stops if a row cannot be recorded safely.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Import transactions'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted || !widget.isCurrent()) {
        if (mounted) setState(() => _status = 'Import cancelled.');
        return;
      }
      final result = await importer.commit(
        intents,
        duplicates: duplicates,
        isCurrent: () => mounted && widget.isCurrent(),
        progress: (count) {
          if (mounted) {
            setState(
              () => _status =
                  'Processed $count of ${intents.length} reviewed rows…',
            );
          }
        },
      );
      if (result.pending != null) widget.onPending(result.pending);
      if (!mounted) return;
      setState(() {
        _changed = result.imported > 0 || result.pending != null;
        _finished = true;
        final unprocessed =
            intents.length - result.imported - result.skipped - result.failed;
        _status =
            '${result.imported} imported · ${result.skipped} skipped · ${result.failed} failed · $unprocessed not processed.'
            '${result.error == null ? '' : '\n${result.error}'}'
            '\nReopen the statement to review remaining rows after resolving any pending transaction.';
      });
    } on StatementFailure catch (error) {
      if (mounted) setState(() => _status = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _status =
              'Duplicate checking failed. No import was started. Try again when connected.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return PopScope(
      canPop: !_busy && !_changed,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Import PDF statement'),
          automaticallyImplyLeading: !_busy && !_changed,
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(TrackXSpace.gutter),
            children: [
              Text(
                'Review statement transactions',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Choose a text-based PDF from your bank or UPI app. Processing stays on this device. Review every selected row before importing.',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy || _finished ? null : _choose,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Choose PDF'),
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(liveRegion: true, child: Text(_status!)),
                ),
              if (preview != null) ...[
                Text(
                  'Detected provider: ${preview.issuer} · generic text parser',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _wallet,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Destination wallet',
                  ),
                  items: [
                    for (final wallet in widget.wallets.activeSummaries)
                      DropdownMenuItem(
                        value: wallet.id,
                        child: Text(wallet.name),
                      ),
                  ],
                  onChanged: _busy || _finished
                      ? null
                      : (value) => setState(() {
                          _wallet = value;
                          _approved.clear();
                        }),
                ),
                const SizedBox(height: 12),
                Text('${_approved.length} reviewed and selected'),
                for (final row in preview.rows)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        _approved.containsKey(row.id)
                            ? Icons.check_circle
                            : Icons.pending_outlined,
                      ),
                      title: Text(
                        row.date == null
                            ? 'Date needs review'
                            : reportingDateLabel(row.date!),
                      ),
                      subtitle: Text(
                        '${row.kind?.label ?? 'Type needs review'} · ${row.amountPaise == null ? 'Amount needs review' : formatRupees(row.amountPaise!)}\n${row.description}',
                      ),
                      trailing: _approved.containsKey(row.id)
                          ? IconButton(
                              tooltip: 'Exclude reviewed row',
                              onPressed: _busy || _finished
                                  ? null
                                  : () => setState(
                                      () => _approved.remove(row.id),
                                    ),
                              icon: const Icon(Icons.close),
                            )
                          : const Icon(Icons.chevron_right),
                      onTap: _wallet == null || _busy || _finished
                          ? null
                          : () => _review(row),
                    ),
                  ),
                if (!_finished)
                  FilledButton(
                    onPressed: _approved.isEmpty || _busy ? null : _confirm,
                    child: const Text('Check duplicates and confirm'),
                  ),
              ],
              if (_finished)
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => Navigator.of(context).pop(_changed),
                  child: const Text('Done'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatementPasswordDialog extends StatefulWidget {
  const _StatementPasswordDialog();
  @override
  State<_StatementPasswordDialog> createState() =>
      _StatementPasswordDialogState();
}

class _StatementPasswordDialogState extends State<_StatementPasswordDialog> {
  final _password = TextEditingController();
  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('PDF password'),
    content: TextField(
      controller: _password,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: const InputDecoration(labelText: 'Statement password'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _password.text),
        child: const Text('Open PDF'),
      ),
    ],
  );
}

class _ReviewRow extends StatefulWidget {
  const _ReviewRow({
    required this.row,
    required this.wallet,
    required this.categories,
    this.previous,
  });
  final StatementRow row;
  final String wallet;
  final List<TransactionCategory> categories;
  final LedgerIntent? previous;
  @override
  State<_ReviewRow> createState() => _ReviewRowState();
}

class _ReviewRowState extends State<_ReviewRow> {
  late DateTime? _day = widget.previous?.occurredAt == null
      ? widget.row.date
      : reportingTime(widget.previous!.occurredAt);
  late TimeOfDay? _time = widget.previous != null
      ? TimeOfDay.fromDateTime(reportingTime(widget.previous!.occurredAt))
      : widget.row.hasTime && widget.row.date != null
      ? TimeOfDay.fromDateTime(reportingTime(widget.row.date!))
      : null;
  late EntryKind? _kind = widget.previous?.kind ?? widget.row.kind;
  late String? _category = widget.previous?.categoryId;
  late final _amount = TextEditingController(
    text: _amountText(widget.previous?.amountPaise ?? widget.row.amountPaise),
  );
  late final _note = TextEditingController(
    text: widget.previous?.note ?? widget.row.description,
  );
  String? _error;

  static String _amountText(int? paise) => paise == null
      ? ''
      : '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _approve() {
    final amount = parseRupees(_amount.text);
    final day = _day;
    final time = _time;
    if (day == null ||
        time == null ||
        amount == null ||
        amount <= 0 ||
        _kind == null) {
      setState(() => _error = 'Confirm a valid date, time, type and amount.');
      return;
    }
    final original = widget.previous?.occurredAt ?? widget.row.date;
    final originalLocal = original == null ? null : reportingTime(original);
    final sameMinute =
        originalLocal != null &&
        originalLocal.year == day.year &&
        originalLocal.month == day.month &&
        originalLocal.day == day.day &&
        originalLocal.hour == time.hour &&
        originalLocal.minute == time.minute;
    final date = reportingDate(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    ).add(Duration(seconds: sameMinute ? originalLocal.second : 0));
    if (date.isAfter(DateTime.now()) ||
        _note.text.runes.length > maxNoteLength) {
      setState(
        () => _error =
            'Use a past date/time and a note of at most 200 characters.',
      );
      return;
    }
    final category = widget.categories
        .where((item) => item.id == _category)
        .firstOrNull;
    final intent = LedgerIntent(
      operationId: widget.row.id,
      kind: _kind!,
      walletId: widget.wallet,
      amountPaise: amount,
      note: _note.text.trim(),
      occurredAt: date,
      categoryId: category?.id,
      categoryNameSnapshot: category?.name,
    );
    try {
      intent.validate();
      Navigator.pop(context, intent);
    } on LedgerFailure catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = reportingTime(DateTime.now());
    final activeCategories = CategoryRegistry(widget.categories).activeFor(
      _kind == EntryKind.credit ? CategoryKind.credit : CategoryKind.debit,
    );
    return AlertDialog(
      title: const Text('Review extracted transaction'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.row.raw, style: Theme.of(context).textTheme.bodySmall),
          if (widget.row.reference != null)
            Text('Reference: ${widget.row.reference}'),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () async {
              final selected = await showDatePicker(
                context: context,
                firstDate: DateTime(1900),
                lastDate: DateTime(now.year, now.month, now.day),
                initialDate: _day == null || _day!.isAfter(now)
                    ? DateTime(now.year, now.month, now.day)
                    : DateTime(_day!.year, _day!.month, _day!.day),
              );
              if (mounted && selected != null) setState(() => _day = selected);
            },
            child: Text(
              _day == null
                  ? 'Choose date'
                  : '${_day!.day}/${_day!.month}/${_day!.year}',
            ),
          ),
          OutlinedButton(
            onPressed: () async {
              final selected = await showTimePicker(
                context: context,
                initialTime: _time ?? const TimeOfDay(hour: 0, minute: 0),
              );
              if (mounted && selected != null) setState(() => _time = selected);
            },
            child: Text(
              _time == null ? 'Choose time (IST)' : _time!.format(context),
            ),
          ),
          if (_time == null)
            TextButton(
              onPressed: () =>
                  setState(() => _time = const TimeOfDay(hour: 0, minute: 0)),
              child: const Text('Use midnight for date-only record'),
            ),
          const SizedBox(height: 8),
          DropdownButtonFormField<EntryKind>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Transaction type'),
            items: const [
              DropdownMenuItem(value: EntryKind.credit, child: Text('Credit')),
              DropdownMenuItem(value: EntryKind.debit, child: Text('Debit')),
            ],
            onChanged: (value) => setState(() {
              _kind = value;
              _category = null;
            }),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount (INR)'),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey(_kind),
            initialValue: _category ?? '',
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              const DropdownMenuItem(value: '', child: Text('Uncategorized')),
              for (final c in activeCategories)
                DropdownMenuItem(
                  value: c.id,
                  child: Text(c.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _kind == null
                ? null
                : (value) =>
                      setState(() => _category = value == '' ? null : value),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Description / reference',
            ),
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Skip'),
        ),
        FilledButton(onPressed: _approve, child: const Text('Approve row')),
      ],
    );
  }
}
