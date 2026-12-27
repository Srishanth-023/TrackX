import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../core/firestore_requests.dart';
import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../ledger/ledger.dart';
import '../categories/categories.dart';
import '../analytics/cash_flow.dart';
import 'financial_export.dart';

enum _Period {
  all('Complete history'),
  day('Today'),
  week('Current week'),
  month('Current month'),
  year('Current year'),
  custom('Custom date range');

  const _Period(this.label);
  final String label;
}

enum _ReportFormat {
  pdf('PDF'),
  csv('CSV'),
  json('JSON');

  const _ReportFormat(this.label);
  final String label;
}

enum _ExportAction {
  report('Preparing transaction report…'),
  backup('Preparing encrypted backup…'),
  inspect('Opening backup…');

  const _ExportAction(this.initialStage);
  final String initialStage;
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
  DateTime? _startDate;
  DateTime? _endDate;
  EntryKind? _kind;
  _ReportFormat _format = _ReportFormat.pdf;
  String? _walletId;
  String? _categoryId;
  String _walletLabel = "All wallets";
  String _categoryLabel = "All categories";
  _ExportAction? _action;
  String? _stage;
  bool _showProgress = false;
  bool _sharePdfAvailable = false;
  ({String message, bool error})? _status;
  bool get _busy => _stage != null;
  late final Future<bool> _encryption = _encryptionAvailable();

  Future<bool> _encryptionAvailable() async {
    try {
      return await _files.invokeMethod<bool>('encryptionAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _pickDate({required bool start}) async {
    final now = reportingTime(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final value = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: today,
      initialDate: start ? _startDate ?? _endDate : _endDate ?? _startDate,
      currentDate: today,
      helpText: start ? 'Choose start date' : 'Choose end date',
    );
    if (!mounted || value == null) return;
    setState(() {
      if (start) {
        _startDate = value;
      } else {
        _endDate = value;
      }
      _clearReportStatus();
    });
  }

  void _clearReportStatus() {
    if (_action == _ExportAction.report) _status = null;
    _sharePdfAvailable = false;
  }

  (DateTime?, DateTime?) _range() {
    final now = reportingTime(DateTime.now());
    switch (_period) {
      case _Period.all:
        return (null, null);
      case _Period.day:
        final day = reportWindow(ReportPeriod.daily, now);
        return (day.start, day.end);
      case _Period.week:
        final week = reportWindow(ReportPeriod.weekly, now);
        return (week.start, week.end);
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
        final start = _startDate;
        final end = _endDate;
        if (start == null || end == null) {
          throw const ExportFailure(
            'Choose both a start date and an end date.',
          );
        }
        if (end.isBefore(start)) {
          throw const ExportFailure(
            'The end date must be on or after the start date.',
          );
        }
        return (
          reportingDate(start.year, start.month, start.day),
          reportingDate(end.year, end.month, end.day + 1),
        );
    }
  }

  Future<bool> _save(Uint8List bytes, String format) async {
    widget.source.checkAccount();
    if (!mounted) return false;
    _showStage('Choose where to save the file…');
    final selected = await _files.invokeMethod<bool>('chooseDestination', {
      'format': format,
    });
    if (selected != true) return false;
    try {
      widget.source.checkAccount();
      if (!mounted) return false;
      _showStage('Saving and verifying the file…', inProgress: true);
      final written = await _files.invokeMethod<bool>('writeSelected', {
        'bytes': bytes,
      });
      if (written != true) {
        throw const ExportFailure(
          'The file could not be verified. Try a different location.',
        );
      }
      return true;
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

  void _showStage(String label, {bool inProgress = false}) {
    if (mounted) {
      setState(() {
        _stage = label;
        _showProgress = inProgress;
      });
    }
  }

  Future<void> _run(
    _ExportAction action,
    Future<String> Function() task,
  ) async {
    if (_busy) return;
    setState(() {
      _action = action;
      _stage = action.initialStage;
      _status = null;
    });
    String? message;
    var error = false;
    try {
      message = await task();
    } on ExportFailure catch (failure) {
      message = failure.message;
      error = true;
    } on FirestoreFailure catch (failure) {
      message = failure.message;
      error = true;
    } on PlatformException catch (failure) {
      message =
          failure.message ??
          'Android could not complete the file operation. Try again.';
      error = true;
    } on MissingPluginException {
      message =
          'The Android file service is unavailable. Reopen TrackX and try again.';
      error = true;
    } on Exception {
      message =
          'TrackX couldn’t complete the operation. Check your connection and try again.';
      error = true;
    } finally {
      if (mounted) {
        setState(() {
          _stage = null;
          _showProgress = false;
          _status = message == null ? null : (message: message, error: error);
        });
      }
    }
  }

  Future<String> _report() async {
    _sharePdfAvailable = false;
    final (from, to) = _range();
    _showStage('Review the report privacy warning…');
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save an unencrypted report?'),
        scrollable: true,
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
    if (accepted != true || !mounted) return 'Report export cancelled.';
    _showStage('Generating the report…', inProgress: true);
    final bytes = await widget.source.report(
      csv: _format == _ReportFormat.csv,
      pdf: _format == _ReportFormat.pdf,
      walletId: _walletId,
      categoryId: _categoryId,
      appVersion: widget.appVersion,
      start: from,
      end: to,
      kind: _kind,
    );
    final saved = await _save(bytes, _format.name);
    if (mounted) {
      setState(
        () => _sharePdfAvailable = saved && _format == _ReportFormat.pdf,
      );
    }
    return saved ? 'Report saved and verified.' : 'Report export cancelled.';
  }

  Future<void> _sharePdf() async {
    try {
      widget.source.checkAccount();
      await _files.invokeMethod<bool>('shareSavedPdf');
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Open your saved PDF in Files to share it.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharePdfAvailable = false);
    }
  }

  Future<String> _backup() async {
    _showStage('Set a passphrase for the backup…');
    final passphrase = await showDialog<String>(
      context: context,
      builder: (_) => const _PassphraseDialog(create: true),
    );
    if (passphrase == null || !mounted) return 'Backup creation cancelled.';
    _showStage(
      'Collecting wallet balances, transactions, and receipts…',
      inProgress: true,
    );
    final plain = await widget.source.backup(widget.appVersion);
    if (!mounted) return 'Backup creation cancelled.';
    _showStage('Encrypting and verifying the backup…', inProgress: true);
    final encrypted = await _crypt('seal', plain, passphrase);
    final verified = await _crypt('unseal', encrypted, passphrase);
    if (!listEquals(plain, verified)) {
      throw const ExportFailure('TrackX couldn’t verify the encrypted backup.');
    }
    return await _save(encrypted, 'txbk')
        ? 'Encrypted backup saved and verified.'
        : 'Backup creation cancelled.';
  }

  Future<String> _inspect() async {
    widget.source.checkAccount();
    _showStage('Choose an encrypted backup file…');
    final bytes = await _files.invokeMethod<Uint8List>('chooseBackup');
    if (bytes == null || !mounted) return 'Backup inspection cancelled.';
    widget.source.checkAccount();
    _showStage('Enter the backup passphrase…');
    final passphrase = await showDialog<String>(
      context: context,
      builder: (_) => const _PassphraseDialog(create: false),
    );
    if (passphrase == null || !mounted) return 'Backup inspection cancelled.';
    _showStage('Verifying the encrypted backup…', inProgress: true);
    final Uint8List plain;
    try {
      plain = await _crypt('unseal', bytes, passphrase);
    } on PlatformException catch (failure) {
      if (failure.code != 'financial-file') rethrow;
      throw const ExportFailure(
        'TrackX couldn’t open this backup. Check the passphrase and select a valid TrackX backup file to try again.',
      );
    }
    widget.source.checkAccount();
    final info = inspectBackup(plain, widget.source.identity);
    if (!mounted) return 'Backup inspection cancelled.';
    _showStage('Backup verified.');
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Verified backup'),
        scrollable: true,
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
    return 'Backup verified.';
  }

  Future<void> _selectPeriod() async {
    final selected = await _choose(
      title: 'Reporting period',
      options: {for (final period in _Period.values) period: period.label},
      current: _period,
    );
    if (!mounted || selected == null) return;
    setState(() {
      _period = selected;
      _clearReportStatus();
    });
  }

  Future<void> _selectAdvancedFilter() async {
    final selected = await _choose(
      title: 'Wallet and category filters',
      options: {
        'wallet': 'Wallet: $_walletLabel',
        'category': 'Category: $_categoryLabel',
      },
      current: '',
    );
    if (!mounted) return;
    if (selected == 'wallet') await _selectWallet();
    if (selected == 'category') await _selectCategory();
  }

  Future<void> _selectWallet() async {
    try {
      final wallet = await widget.source.reportWallets();
      if (!mounted) return;
      final options = {
        (id: null as String?): 'All wallets',
        for (final item in wallet.allKnownSummaries)
          (id: item.id as String?): item.archived
              ? '${item.name} (Archived)'
              : item.name,
      };
      final selected = await _choose(
        title: 'Wallet',
        options: options,
        current: (id: _walletId),
      );
      if (!mounted || selected == null) return;
      setState(() {
        _walletId = selected.id;
        _walletLabel = options[selected]!;
        _clearReportStatus();
      });
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Wallet filters could not be loaded. Try again.'),
          ),
        );
      }
    }
  }

  Future<void> _selectCategory() async {
    try {
      final categories =
          await widget.source.categories?.fetchCategories(
            includeArchived: true,
          ) ??
          DefaultCategoryCatalog.allDefaults;
      if (!mounted) return;
      final options = {
        (id: null as String?): 'All categories',
        (id: uncategorizedCategoryId as String?): 'Uncategorized',
        for (final category in categories)
          (id: category.id as String?):
              '${category.name} (${category.kind.name})',
      };
      final selected = await _choose(
        title: 'Category',
        options: options,
        current: (id: _categoryId),
      );
      if (!mounted || selected == null) return;
      setState(() {
        _categoryId = selected.id;
        _categoryLabel = options[selected]!;
        _clearReportStatus();
      });
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Categories could not be loaded. Try again.'),
          ),
        );
      }
    }
  }

  Future<void> _selectKind() async {
    // Wrap the nullable filter so dismissing the sheet leaves it unchanged.
    final selected = await _choose(
      title: 'Transaction type',
      options: {
        (kind: null as EntryKind?): 'All types',
        for (final kind in EntryKind.values) (kind: kind): kind.label,
      },
      current: (kind: _kind),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _kind = selected.kind;
      _clearReportStatus();
    });
  }

  Future<T?> _choose<T extends Object>({
    required String title,
    required Map<T, String> options,
    required T current,
  }) => showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 480),
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: TrackXSpace.m),
        child: Material(
          elevation: 3,
          clipBehavior: Clip.antiAlias,
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(TrackXSpace.s),
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  TrackXSpace.s,
                  TrackXSpace.m,
                  TrackXSpace.s,
                  TrackXSpace.s,
                ),
                child: FinanceHeading(title),
              ),
              for (final option in options.entries)
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      TrackXSpace.fieldRadius,
                    ),
                  ),
                  title: Text(option.value),
                  selected: option.key == current,
                  selectedColor: Theme.of(
                    context,
                  ).colorScheme.onPrimaryContainer,
                  selectedTileColor: Theme.of(
                    context,
                  ).colorScheme.primaryContainer,
                  trailing: option.key == current
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(context, option.key),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _feedback({required bool report}) {
    if (_action == null || (_action == _ExportAction.report) != report) {
      return const SizedBox.shrink();
    }
    final stage = _stage;
    final status = _status;
    if (stage == null && status == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: TrackXSpace.m),
      child: stage != null
          ? Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(stage),
                  if (_showProgress) ...[
                    const SizedBox(height: TrackXSpace.s),
                    const LinearProgressIndicator(),
                  ],
                ],
              ),
            )
          : _ExportNotice(
              icon: status!.error ? Icons.error_outline : Icons.info_outline,
              message: status.message,
              error: status.error,
            ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        toolbarHeight: MediaQuery.textScalerOf(
          context,
        ).scale(52).clamp(kToolbarHeight, double.infinity),
        leading: IconButton(
          icon: const BackButtonIcon(),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: _busy ? null : () => Navigator.maybePop(context),
        ),
        title: const Text('Export & backup', maxLines: 2),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, viewport) {
            final compact = viewport.maxHeight < 660 || viewport.maxWidth < 360;
            const outerPadding = EdgeInsets.fromLTRB(
              TrackXSpace.m,
              TrackXSpace.xs,
              TrackXSpace.m,
              TrackXSpace.m,
            );
            final cardPadding = EdgeInsets.all(
              compact ? TrackXSpace.m : TrackXSpace.l,
            );
            final innerGap = compact ? TrackXSpace.s : TrackXSpace.m;
            final panelContentWidth =
                (viewport.maxWidth - outerPadding.horizontal).clamp(
                  0.0,
                  580.0,
                ) -
                cardPadding.horizontal;
            final sideBySide =
                panelContentWidth >=
                MediaQuery.textScalerOf(context).scale(256);
            final minBodyHeight = (viewport.maxHeight - outerPadding.vertical)
                .clamp(0.0, double.infinity);
            return SingleChildScrollView(
              padding: outerPadding,
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 580,
                    minHeight: minBodyHeight,
                  ),
                  child: _ExportSections(
                    gap: innerGap,
                    reportShare: 0.74,
                    report: FinancePanel(
                      padding: cardPadding,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _ExportSectionHeading(
                            icon: Icons.description_outlined,
                            title: 'Transaction reports',
                            action: IconButton(
                              tooltip:
                                  'Wallet and category filters: $_walletLabel, $_categoryLabel',
                              onPressed: _busy ? null : _selectAdvancedFilter,
                              icon: Icon(
                                _walletId != null || _categoryId != null
                                    ? Icons.filter_alt
                                    : Icons.filter_alt_outlined,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: TrackXSpace.s),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _ExportFieldPair(
                                  sideBySide: sideBySide,
                                  first: _ExportSelection(
                                    label: 'Reporting period',
                                    value: _period.label,
                                    onTap: _busy ? null : _selectPeriod,
                                  ),
                                  second: _ExportSelection(
                                    label: 'Transaction type',
                                    value: _kind?.label ?? 'All types',
                                    onTap: _busy ? null : _selectKind,
                                  ),
                                ),
                                if (_period == _Period.custom) ...[
                                  const SizedBox(height: TrackXSpace.s),
                                  _ExportFieldPair(
                                    sideBySide: sideBySide,
                                    first: _dateControl(
                                      context,
                                      'Start date',
                                      _startDate,
                                      start: true,
                                    ),
                                    second: _dateControl(
                                      context,
                                      'End date',
                                      _endDate,
                                      start: false,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: TrackXSpace.s),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'File format',
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                                const SizedBox(height: TrackXSpace.xs),
                                _formatOptions(context),
                              ],
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.only(top: TrackXSpace.s),
                            child: _ExportNotice(
                              icon: Icons.info_outline,
                              message: 'Report files are unencrypted.',
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: TrackXSpace.s),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _feedback(report: true),
                                if (_sharePdfAvailable)
                                  OutlinedButton.icon(
                                    onPressed: _busy ? null : _sharePdf,
                                    icon: const Icon(Icons.share_outlined),
                                    label: const Text('Share saved PDF'),
                                  ),
                                FilledButton.icon(
                                  onPressed: _busy
                                      ? null
                                      : () =>
                                            _run(_ExportAction.report, _report),
                                  icon: const Icon(
                                    Icons.file_download_outlined,
                                  ),
                                  label: const Text(
                                    'Export transaction report',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    backup: FinancePanel(
                      padding: cardPadding,
                      child: FutureBuilder<bool>(
                        future: _encryption,
                        builder: (context, snapshot) {
                          final ready =
                              snapshot.connectionState == ConnectionState.done;
                          final supported = ready && snapshot.data == true;
                          final Widget primaryAction;
                          if (!ready) {
                            primaryAction = const LinearProgressIndicator(
                              semanticsLabel:
                                  'Checking encrypted backup support',
                            );
                          } else if (!supported) {
                            primaryAction = const _ExportNotice(
                              icon: Icons.info_outline,
                              message:
                                  'Encrypted backups require Android 8 or newer.',
                            );
                          } else {
                            primaryAction = FilledButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _run(_ExportAction.backup, _backup),
                              icon: const Icon(Icons.lock_outline),
                              label: const Text('Create encrypted backup'),
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const _ExportSectionHeading(
                                icon: Icons.shield_outlined,
                                title: 'Encrypted backup',
                              ),
                              Padding(
                                padding: EdgeInsets.only(top: innerGap),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _feedback(report: false),
                                    primaryAction,
                                  ],
                                ),
                              ),
                              if (supported)
                                Padding(
                                  padding: EdgeInsets.only(top: innerGap),
                                  child: OutlinedButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => _run(
                                            _ExportAction.inspect,
                                            _inspect,
                                          ),
                                    icon: const Icon(Icons.fact_check_outlined),
                                    label: const Text('Inspect backup'),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );

  Widget _dateControl(
    BuildContext context,
    String label,
    DateTime? date, {
    required bool start,
  }) => _ExportSelection(
    label: label,
    value: date == null
        ? 'Select date'
        : MaterialLocalizations.of(context).formatMediumDate(date),
    icon: Icons.calendar_today_outlined,
    onTap: _busy ? null : () => _pickDate(start: start),
  );

  Widget _formatOptions(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final (index, format) in _ReportFormat.values.indexed) ...[
          if (index > 0) const SizedBox(width: TrackXSpace.s),
          Expanded(
            child: Semantics(
              selected: _format == format,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _format == format
                      ? colors.onPrimaryContainer
                      : colors.onSurface,
                  backgroundColor: _format == format
                      ? colors.primaryContainer
                      : colors.surface,
                  side: BorderSide(
                    color: _format == format ? colors.primary : colors.outline,
                    width: _format == format ? 2 : 1,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: TrackXSpace.s,
                  ),
                ),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _format = format;
                        _clearReportStatus();
                      }),
                child: Text(format.label),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ExportSections extends MultiChildRenderObjectWidget {
  /// Places the report and backup cards vertically, distributing any remaining
  /// viewport height between them without ever shrinking below content size.
  _ExportSections({
    required this.gap,
    required this.reportShare,
    required Widget report,
    required Widget backup,
  }) : super(children: [report, backup]);

  final double gap;
  final double reportShare;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderExportSections(gap, reportShare);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderExportSections renderObject,
  ) {
    renderObject
      ..gap = gap
      ..reportShare = reportShare;
  }
}

class _ExportSectionsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderExportSections extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ExportSectionsParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ExportSectionsParentData> {
  _RenderExportSections(this._gap, this._reportShare);

  double _gap;
  set gap(double value) {
    if (_gap == value) return;
    _gap = value;
    markNeedsLayout();
  }

  double _reportShare;
  set reportShare(double value) {
    if (_reportShare == value) return;
    _reportShare = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ExportSectionsParentData) {
      child.parentData = _ExportSectionsParentData();
    }
  }

  ({double width, double reportHeight, double backupHeight, double totalHeight})
  _measure(BoxConstraints constraints) {
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : 580.0;
    final loose = BoxConstraints.tightFor(width: width);
    final report = firstChild!;
    final backup = lastChild!;
    final reportNatural = report.getDryLayout(loose).height;
    final backupNatural = backup.getDryLayout(loose).height;
    final naturalTotal = reportNatural + _gap + backupNatural;
    final targetTotal = math.max(constraints.minHeight, naturalTotal);
    final surplus = math.max(0.0, targetTotal - naturalTotal);
    final reportHeight = reportNatural + surplus * _reportShare;
    final backupHeight = backupNatural + surplus * (1.0 - _reportShare);
    return (
      width: width,
      reportHeight: reportHeight,
      backupHeight: backupHeight,
      totalHeight: reportHeight + _gap + backupHeight,
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final layout = _measure(constraints);
    return constraints.constrain(Size(layout.width, layout.totalHeight));
  }

  @override
  void performLayout() {
    final layout = _measure(constraints);
    final report = firstChild!;
    final backup = lastChild!;
    report.layout(
      BoxConstraints.tightFor(width: layout.width, height: layout.reportHeight),
      parentUsesSize: true,
    );
    backup.layout(
      BoxConstraints.tightFor(width: layout.width, height: layout.backupHeight),
      parentUsesSize: true,
    );
    (report.parentData as _ExportSectionsParentData).offset = Offset.zero;
    (backup.parentData as _ExportSectionsParentData).offset = Offset(
      0,
      report.size.height + _gap,
    );
    size = constraints.constrain(
      Size(layout.width, report.size.height + _gap + backup.size.height),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

class _ExportFieldPair extends StatelessWidget {
  const _ExportFieldPair({
    required this.sideBySide,
    required this.first,
    required this.second,
  });

  final bool sideBySide;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    if (sideBySide) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: first),
            const SizedBox(width: TrackXSpace.s),
            Expanded(child: second),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        first,
        const SizedBox(height: TrackXSpace.s),
        second,
      ],
    );
  }
}

class _ExportSectionHeading extends StatelessWidget {
  const _ExportSectionHeading({
    required this.icon,
    required this.title,
    this.action,
  });

  final Widget? action;

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        FinanceIcon(icon),
        const SizedBox(width: TrackXSpace.m),
        Expanded(child: FinanceHeading(title)),
        ?action,
      ],
    );
  }
}

class _ExportSelection extends StatelessWidget {
  const _ExportSelection({
    required this.label,
    required this.value,
    required this.onTap,
    this.icon = Icons.expand_more_rounded,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: TrackXSpace.tap),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TrackXSpace.s,
                vertical: TrackXSpace.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: theme.textTheme.labelMedium),
                        Text(value, style: theme.textTheme.bodyMedium),
                      ],
                    ),
                  ),
                  const SizedBox(width: TrackXSpace.xs),
                  Icon(icon, size: 18, color: colors.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExportNotice extends StatelessWidget {
  const _ExportNotice({
    required this.icon,
    required this.message,
    this.error = false,
  });

  final IconData icon;
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final foreground = error
        ? colors.onErrorContainer
        : colors.onSurfaceVariant;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: error ? colors.errorContainer : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.all(TrackXSpace.s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: TrackXSpace.s),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
    String? Function(String?) validate, {
    required bool next,
  }) => TextFormField(
    controller: controller,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    textInputAction: next ? TextInputAction.next : TextInputAction.done,
    onFieldSubmitted: next ? null : (_) => _submit(),
    decoration: InputDecoration(labelText: label),
    validator: validate,
  );

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, _primary.text);
    }
  }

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
          Text(
            widget.create
                ? 'The backup includes wallets, transactions, and receipts. Use 12 to 128 characters and store the passphrase separately.'
                : 'Enter the passphrase you used to create this backup.',
          ),
          const SizedBox(height: TrackXSpace.m),
          _field(
            _primary,
            'Passphrase',
            (value) => (value?.length ?? 0) < 12 || (value?.length ?? 0) > 128
                ? 'Enter 12 to 128 characters.'
                : null,
            next: widget.create,
          ),
          if (widget.create) ...[
            const SizedBox(height: TrackXSpace.m),
            _field(
              _confirm,
              'Confirm passphrase',
              (value) => value == _primary.text ? null : 'Passphrases differ.',
              next: false,
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Continue')),
    ],
  );
}
