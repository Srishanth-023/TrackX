import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import '../../app/trackx_typography.dart';
import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../categories/categories.dart';
import '../categories/category_selector.dart';
import '../home/home_view_model.dart';
import '../wallets/wallets.dart';
import 'ledger.dart';

class LedgerDialog extends StatefulWidget {
  LedgerDialog({
    super.key,
    required this.kind,
    required this.repository,
    required this.onUnconfirmed,
    this.onCommitted,
    String? walletId,
    WalletKind? wallet,
    this.destinationId,
    this.balancePaise,
    this.cashPaise,
    this.digitalPaise,
    this.balance,
    this.readBalance,
    this.retry,
    this.entry,
    this.initialAmountPaise,
    this.initialNote,
    this.initialCategoryId,
    this.initialCategoryNameSnapshot,
    this.categoryRepository,
    this.categories,
    this.reminderId,
    this.reminderOccurrenceKey,
    this.reminderTitle,
  }) : walletId =
           walletId ??
           wallet?.name ??
           (kind == EntryKind.transfer || kind == EntryKind.adjustment
               ? cashWalletId
               : null);

  final EntryKind kind;
  final LedgerRepository repository;
  final ValueChanged<LedgerIntent?> onUnconfirmed;
  final ValueChanged<LedgerIntent>? onCommitted;
  final String? walletId;
  final String? destinationId;
  final int? balancePaise;
  final int? cashPaise;
  final int? digitalPaise;
  final WalletBalance? balance;
  final Future<WalletBalance?> Function()? readBalance;
  final LedgerIntent? retry;
  final LedgerEntry? entry;
  final int? initialAmountPaise;
  final String? initialNote;
  final String? initialCategoryId;
  final String? initialCategoryNameSnapshot;
  final CategoryRepository? categoryRepository;
  final List<TransactionCategory>? categories;
  final String? reminderId;
  final String? reminderOccurrenceKey;
  final String? reminderTitle;

  @override
  State<LedgerDialog> createState() => _LedgerDialogState();
}

class _LedgerDialogState extends State<LedgerDialog> {
  final _form = GlobalKey<FormState>();
  final _walletFieldKey = GlobalKey<FormFieldState<String?>>();
  late WalletBalance? _balance =
      widget.balance ??
      switch ((widget.cashPaise, widget.digitalPaise)) {
        (final cash?, final digital?) => WalletBalance(
          cashPaise: cash,
          digitalPaise: digital,
        ),
        _ => null,
      };
  late String? _walletId =
      widget.retry?.walletId ?? widget.entry?.walletId ?? widget.walletId;
  late String? _destinationId = _initialDestination();
  late LedgerIntent? _intent = widget.retry;
  late bool _unconfirmed = widget.retry != null;
  late final _amount = TextEditingController(
    text: _input(widget.retry?.amountPaise ?? _initialPaise),
  );
  late final _note = TextEditingController(
    text: widget.retry?.note ?? widget.entry?.note ?? widget.initialNote,
  );
  late DateTime? _occurrence =
      widget.retry?.occurredAt ?? widget.entry?.occurredAt;
  late String? _categoryId =
      widget.retry?.categoryId ??
      widget.entry?.categoryId ??
      widget.initialCategoryId;
  late String? _categoryNameSnapshot =
      widget.retry?.categoryNameSnapshot ??
      widget.entry?.categoryNameSnapshot ??
      widget.initialCategoryNameSnapshot;
  late List<TransactionCategory> _categories =
      widget.categories ?? DefaultCategoryCatalog.allDefaults;
  String? _error;
  bool _busy = false;
  bool _loadingBalance = false;

  bool get _transfer => widget.kind == EntryKind.transfer;

  List<WalletSummary> get _wallets =>
      _balance?.activeSummaries ??
      const [
        WalletSummary(
          id: cashWalletId,
          name: 'Cash',
          balancePaise: 0,
          icon: Icons.payments_outlined,
          color: WalletColor.emerald,
        ),
        WalletSummary(
          id: defaultDigitalWalletId,
          name: 'Digital',
          balancePaise: 0,
          icon: Icons.account_balance_outlined,
          color: WalletColor.indigo,
        ),
      ];

  String? _initialDestination() {
    if (widget.kind != EntryKind.transfer) return null;
    if (widget.retry?.destinationId case final d?) return d;
    if (widget.entry?.destinationId case final d?) return d;
    final src = _walletId ?? cashWalletId;
    if (widget.destinationId case final d? when d != src) return d;
    return _wallets.firstWhere((w) => w.id != src).id;
  }

  int? get _initialPaise =>
      widget.entry?.amountPaise ??
      widget.initialAmountPaise ??
      (widget.kind == EntryKind.adjustment && _walletId != null
          ? (widget.balancePaise ?? _balance?.balanceFor(_walletId!))
          : null);

  String? _input(int? paise) {
    if (paise == null) return null;
    return '${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    if ((_transfer || _balance == null) && widget.readBalance != null) {
      if (_balance == null) _refreshBalance();
    }
    if (widget.categories == null &&
        widget.categoryRepository != null &&
        CategoryKind.fromEntryKind(widget.kind) != null) {
      _refreshCategories();
    }
  }

  Future<void> _refreshCategories() async {
    final repo = widget.categoryRepository;
    if (repo == null) return;
    try {
      final fetched = await repo.fetchCategories(includeArchived: true);
      if (mounted) setState(() => _categories = fetched);
    } on Exception {
      // Falls back to default category catalog cleanly.
    }
  }

  Future<void> _refreshBalance() async {
    final readBalance = widget.readBalance;
    if (readBalance == null || _loadingBalance) return;
    setState(() => _loadingBalance = true);
    WalletBalance? latest;
    try {
      latest = await readBalance();
    } on Exception {
      // Saving still validates atomically against the server balance.
    } finally {
      if (mounted) {
        setState(() {
          if (latest != null) {
            _balance = latest;
            if (_walletId != null &&
                !latest.isActiveWallet(_walletId!) &&
                widget.retry == null &&
                widget.entry == null) {
              _walletId = _transfer || widget.kind == EntryKind.adjustment
                  ? cashWalletId
                  : null;
              _walletFieldKey.currentState?.didChange(_walletId);
            }
          }
          _loadingBalance = false;
        });
      }
    }
  }

  String _nameOf(String id) =>
      _balance?.nameFor(id) ??
      _wallets.where((w) => w.id == id).firstOrNull?.name ??
      (isCashWalletId(id) ? 'Cash' : 'Digital');

  LedgerIntent _newIntent(String id, int paise) {
    final walletId = _walletId!;
    final targetId = _transfer
        ? (_destinationId ?? _otherThan(walletId))
        : null;
    final categoryKind = CategoryKind.fromEntryKind(widget.kind);
    final selectedCatId = categoryKind == null ? null : _categoryId;
    final resolvedCatName = selectedCatId == null
        ? null
        : (_categories.where((c) => c.id == selectedCatId).firstOrNull?.name ??
              _categoryNameSnapshot);
    final clearedCategory =
        widget.entry?.categoryId != null && selectedCatId == null ||
        (widget.retry?.categoryCleared == true && selectedCatId == null);
    return LedgerIntent(
      operationId: id,
      kind: widget.kind,
      walletId: walletId,
      destinationId: targetId,
      walletNameSnapshot: _nameOf(walletId),
      destinationNameSnapshot: targetId == null ? null : _nameOf(targetId),
      categoryId: selectedCatId,
      categoryNameSnapshot: resolvedCatName,
      categoryCleared: clearedCategory,
      reminderId: widget.retry?.reminderId ?? widget.reminderId,
      reminderOccurrenceKey:
          widget.retry?.reminderOccurrenceKey ?? widget.reminderOccurrenceKey,
      amountPaise: paise,
      note: _note.text.trim(),
      occurredAt: _occurrence ?? DateTime.now(),
      entryId: widget.entry?.id,
      expectedRevision: widget.entry?.revision,
    );
  }

  String _otherThan(String id) =>
      _wallets.firstWhere((w) => w.id != id, orElse: () => _wallets.first).id;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || (!_unconfirmed && _form.currentState?.validate() != true)) {
      return;
    }
    final intent =
        _intent ??
        _newIntent(LedgerIntent.newOperationId(), parseRupees(_amount.text)!);
    _intent = intent;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.commit(intent);
      widget.onUnconfirmed(null);
      if (mounted) widget.onCommitted?.call(intent);
      if (mounted) {
        if (!MediaQuery.disableAnimationsOf(context)) {
          HapticFeedback.selectionClick();
        }
        Navigator.of(context).pop(true);
      }
    } on LedgerFailure catch (error) {
      _showFailure(error.message, uncertain: error.uncertain);
    } on Exception {
      _showFailure(
        'TrackX couldn’t confirm the transaction. Retry to check its status.',
        uncertain: true,
      );
    }
  }

  void _showFailure(String message, {required bool uncertain}) {
    widget.onUnconfirmed(uncertain ? _intent : null);
    if (!mounted) return;
    setState(() {
      _error = message;
      _busy = false;
      _unconfirmed = uncertain;
      if (!uncertain) _intent = null;
    });
    if (!uncertain) _refreshBalance();
  }

  void _setSourceWallet(String walletId) {
    setState(() {
      if (_transfer && walletId == _destinationId) {
        _destinationId = _walletId ?? _otherThan(walletId);
      }
      _walletId = walletId;
      if (widget.kind == EntryKind.adjustment) {
        final bal = _balance?.balanceFor(walletId);
        if (bal != null) _amount.text = _input(bal) ?? '';
      }
      _error = null;
    });
    _walletFieldKey.currentState?.didChange(walletId);
    _walletFieldKey.currentState?.validate();
  }

  void _setDestinationWallet(String targetId) => setState(() {
    if (targetId == _walletId) {
      _walletId = _destinationId ?? _otherThan(targetId);
    }
    _destinationId = targetId;
    _error = null;
  });

  void _swapDirection() => setState(() {
    final oldSource = _walletId ?? cashWalletId;
    _walletId = _destinationId ?? _otherThan(oldSource);
    _destinationId = oldSource;
    _error = null;
  });

  Widget _transferPreview(BuildContext context) {
    final balance = _balance;
    final paise = parseRupees(_amount.text);
    final figures = TrackXTypography.financial(
      Theme.of(context).textTheme.bodyMedium!,
    );
    final sourceId = _walletId ?? cashWalletId;
    final dstId = _destinationId ?? _otherThan(sourceId);
    String? message;
    List<({String name, int afterPaise})>? projected;
    if (_unconfirmed) {
      message = 'Retry to confirm whether this transfer was saved.';
    } else if (_loadingBalance) {
      message = 'Checking wallet balances…';
    } else if (balance == null) {
      message = 'TrackX will check both balances when you confirm.';
    } else if (paise == null || paise == 0) {
      message = 'Enter an amount to preview both balances.';
    } else {
      try {
        final mutation = planLedgerMutation(
          _newIntent('', paise),
          cashPaise: balance.cashPaise,
          digitalBalances: balance.activeDigitalBalances,
          previous: widget.entry,
        );
        int after(String id) {
          final before = balance.balanceFor(id) ?? 0;
          final delta = isCashWalletId(id)
              ? mutation.cashDelta
              : (mutation.digitalDeltas[id] ?? 0);
          return before + delta;
        }

        projected = [
          (name: _nameOf(sourceId), afterPaise: after(sourceId)),
          (name: _nameOf(dstId), afterPaise: after(dstId)),
        ];
      } on LedgerFailure catch (failure) {
        message = failure.message;
      }
    }
    return FinancePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FinanceHeading('Transfer preview'),
          const SizedBox(height: TrackXSpace.s),
          if (projected != null && balance != null) ...[
            for (final item in projected)
              Text(
                '${item.name}  ${formatRupees(item.afterPaise)}',
                style: figures,
              ),
            const SizedBox(height: TrackXSpace.xs),
            Text(
              'Total stays ${formatRupees(balance.totalPaise)}',
              style: figures.copyWith(fontWeight: FontWeight.w600),
            ),
          ] else
            Text(message!),
        ],
      ),
    );
  }

  Future<void> _chooseOccurrence() async {
    final current = reportingTime(_occurrence ?? DateTime.now());
    final now = reportingTime(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    final selected = DateTime(current.year, current.month, current.day);
    final date = await showDatePicker(
      context: context,
      initialDate: selected.isAfter(today) ? today : selected,
      firstDate: DateTime(current.year < 1900 ? current.year : 1900),
      lastDate: today,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current.hour, minute: current.minute),
    );
    if (time == null || !mounted) return;
    final chosen = reportingDate(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (chosen.isAfter(DateTime.now())) {
      setState(
        () => _error = 'Choose a date and time that has already occurred.',
      );
      return;
    }
    setState(() {
      _occurrence = chosen;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final figures = TrackXTypography.financial(theme.textTheme.bodyMedium!);
    final adjustment = widget.kind == EntryKind.adjustment;
    final entry = widget.entry;
    final editing = entry != null || widget.retry?.isEdit == true;
    final editable = !_busy && !_unconfirmed;
    final current = _walletId == null ? null : _balance?.balanceFor(_walletId!);
    final fieldText = _input(_initialPaise) ?? '';
    final dstId = _destinationId;
    final changed =
        editable &&
        (_amount.text != fieldText ||
            _note.text != (entry?.note ?? widget.initialNote ?? '') ||
            _walletId != (entry?.walletId ?? widget.walletId) ||
            dstId != entry?.destinationId ||
            _categoryId != (entry?.categoryId ?? widget.initialCategoryId) ||
            _occurrence != entry?.occurredAt);
    final categoryKind = CategoryKind.fromEntryKind(widget.kind);
    final walletName = _walletId == null ? 'Wallet' : _nameOf(_walletId!);
    return PopScope(
      canPop: !_busy && !changed,
      child: FinanceSheet(
        title: adjustment
            ? 'Edit $walletName balance'
            : _transfer && !editing
            ? 'Transfer between wallets'
            : editing
            ? 'Edit ${widget.kind.label.toLowerCase()}'
            : widget.kind.label,
        body: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.reminderId != null && !editing) ...[
                FinancePanel(
                  padding: const EdgeInsets.all(TrackXSpace.m),
                  child: Row(
                    children: [
                      Icon(
                        Icons.event_repeat_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: TrackXSpace.m),
                      Expanded(
                        child: Text(
                          widget.reminderTitle == null
                              ? 'Confirm actual deduction before recording this scheduled debit.'
                              : '${widget.reminderTitle} · Confirm actual deduction before saving.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: TrackXSpace.m),
              ],
              if (_transfer && !editing) ...[
                Text(
                  _wallets.length <= 2
                      ? 'Move money between Cash and ${_nameOf(defaultDigitalWalletId)}.'
                      : 'Move money between your active wallets.',
                ),
                const SizedBox(height: TrackXSpace.s),
              ],
              if (entry != null) ...[
                Text(
                  'Saved: ${formatRupees(entry.amountPaise)} · ${entry.walletLabelFor(_balance)}',
                  style: figures,
                ),
                Text(
                  '${reportingDateLabel(entry.occurredAt)} at ${reportingClock(entry.occurredAt)}',
                ),
                const SizedBox(height: 12),
              ],
              if (_transfer) ...[
                Row(
                  children: [
                    const Expanded(child: Text('From wallet')),
                    IconButton(
                      tooltip: 'Switch transfer direction',
                      icon: const Icon(Icons.swap_vert_rounded),
                      onPressed: editable ? _swapDirection : null,
                    ),
                  ],
                ),
                _walletPicker(
                  _walletId ?? cashWalletId,
                  editable ? _setSourceWallet : null,
                ),
                if (current != null) ...[
                  const SizedBox(height: TrackXSpace.s),
                  Text(
                    'Available in $walletName: ${formatRupees(current)}',
                    style: figures,
                  ),
                ],
                const SizedBox(height: TrackXSpace.m),
                const Text('To wallet'),
                const SizedBox(height: TrackXSpace.xs),
                _walletPicker(
                  dstId ?? _otherThan(_walletId ?? cashWalletId),
                  editable ? _setDestinationWallet : null,
                  excludeId: _wallets.length > 2 ? _walletId : null,
                ),
                const SizedBox(height: TrackXSpace.l),
              ],
              TextFormField(
                controller: _amount,
                autofocus:
                    editable &&
                    !editing &&
                    !_transfer &&
                    widget.initialAmountPaise == null,
                onChanged: (_) => setState(() {}),
                enabled: editable,
                style: TrackXTypography.financial(
                  theme.textTheme.headlineSmall!,
                ),
                textInputAction: adjustment
                    ? TextInputAction.done
                    : TextInputAction.next,
                onFieldSubmitted: adjustment && editable
                    ? (_) => _save()
                    : null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: adjustment ? 'New balance' : 'Amount',
                  prefixText: '₹ ',
                ),
                validator: (value) {
                  final input = value?.trim() ?? '';
                  final paise = parseRupees(input);
                  if (_transfer) {
                    if (input.isEmpty) return 'Enter an amount to transfer.';
                    if (paise == 0 || input.startsWith('-')) {
                      return 'Enter an amount greater than ₹0.00.';
                    }
                    if (RegExp(r'^\d+\.\d{3,}$').hasMatch(input)) {
                      return 'Use up to two decimal places.';
                    }
                  }
                  if (paise == null || (!adjustment && paise == 0)) {
                    return 'Enter a valid amount up to ₹10,00,000.00.';
                  }
                  return null;
                },
              ),
              if (!adjustment && !_transfer) ...[
                const SizedBox(height: TrackXSpace.l),
                FormField<String?>(
                  key: _walletFieldKey,
                  initialValue: _walletId,
                  validator: (_) =>
                      _walletId == null ? 'Select a wallet.' : null,
                  builder: (field) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Wallet',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: TrackXSpace.s),
                      _walletPicker(
                        _walletId,
                        editable ? _setSourceWallet : null,
                      ),
                      if (field.hasError) ...[
                        const SizedBox(height: TrackXSpace.s),
                        Text(
                          field.errorText!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (current != null) ...[
                  const SizedBox(height: TrackXSpace.s),
                  Text(
                    'Available in $walletName: ${formatRupees(current)}',
                    style: figures,
                  ),
                ],
              ],
              if (categoryKind != null) ...[
                const SizedBox(height: TrackXSpace.l),
                CompactCategorySelector(
                  kind: categoryKind,
                  categories: _categories,
                  selectedId: _categoryId,
                  snapshotName: _categoryNameSnapshot,
                  enabled: editable,
                  repository: widget.categoryRepository,
                  onSelected: (choice) => setState(() {
                    _categoryId = choice.id;
                    _categoryNameSnapshot = choice.name;
                  }),
                  onCreated: (created) => setState(() {
                    _categories = [..._categories, created];
                  }),
                ),
              ],
              if (!adjustment) ...[
                const SizedBox(height: TrackXSpace.l),
                TextFormField(
                  controller: _note,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.done,
                  enabled: editable,
                  maxLength: maxNoteLength,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                  ),
                  validator: (value) =>
                      (value?.runes.length ?? 0) > maxNoteLength
                      ? 'Use up to 200 characters.'
                      : null,
                ),
              ],
              if (_occurrence case final occurrence?
                  when editing || widget.reminderId != null)
                TextButton(
                  onPressed: editable ? _chooseOccurrence : null,
                  child: Text(
                    '${reportingDateLabel(occurrence)} · ${reportingClock(occurrence)} IST',
                  ),
                ),
              if (_transfer) ...[
                const SizedBox(height: TrackXSpace.m),
                _transferPreview(context),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: TrackXSpace.s),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(_unconfirmed ? 'Close' : 'Cancel'),
          ),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(
              _busy
                  ? 'Saving…'
                  : _unconfirmed
                  ? 'Retry'
                  : _transfer && !editing
                  ? 'Confirm transfer'
                  : 'Save',
            ),
          ),
        ],
      ),
    );
  }

  Widget _walletPicker(
    String? selected,
    ValueChanged<String>? onChanged, {
    String? excludeId,
  }) {
    final options = [
      for (final w in _wallets)
        if (w.id != excludeId) w,
    ];
    final validSelection =
        selected != null && options.any((w) => w.id == selected);
    if (_wallets.length <= 2 && excludeId == null) {
      return SegmentedButton<String>(
        segments: [
          for (final w in options)
            ButtonSegment(value: w.id, label: Text(w.name)),
        ],
        selected: {if (validSelection) selected},
        emptySelectionAllowed: !validSelection,
        showSelectedIcon: false,
        onSelectionChanged: onChanged == null
            ? null
            : (selection) {
                if (selection.isEmpty) return;
                onChanged(selection.single);
              },
      );
    }
    final brightness = Theme.of(context).brightness;
    return Wrap(
      spacing: TrackXSpace.s,
      runSpacing: TrackXSpace.s,
      children: [
        for (final w in options)
          ChoiceChip(
            label: Text(w.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            avatar: Icon(w.icon, size: 18, color: w.color.resolve(brightness)),
            selected: w.id == selected,
            onSelected: onChanged == null ? null : (_) => onChanged(w.id),
          ),
      ],
    );
  }
}
