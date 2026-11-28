import 'package:flutter/material.dart';

import '../../core/format_rupees.dart';
import '../../core/reporting_time.dart';
import '../ledger/ledger.dart';
import '../ledger/ledger_dialog.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({
    super.key,
    required this.ledger,
    required this.active,
    required this.onLedgerChanged,
    required this.onUnconfirmed,
    required this.cacheRevision,
    this.initialPending,
    this.blockedByOtherOperation = false,
  });

  final LedgerRepository ledger;
  final bool active;
  final VoidCallback onLedgerChanged;
  final ValueChanged<bool> onUnconfirmed;
  final int cacheRevision;
  final LedgerIntent? initialPending;
  final bool blockedByOtherOperation;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  List<LedgerEntry> _entries = const [];
  LedgerCursor? _next;
  late LedgerIntent? _unconfirmed = widget.initialPending;
  bool _loading = false;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load(refresh: true);
  }

  @override
  void didUpdateWidget(covariant LogsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final cacheCleared = oldWidget.cacheRevision != widget.cacheRevision;
    if (cacheCleared) {
      _request++;
      _entries = const [];
      _next = null;
      _loading = false;
      _error = null;
    }
    if (widget.active &&
        (cacheCleared ||
            !oldWidget.active ||
            oldWidget.ledger != widget.ledger)) {
      _load(refresh: true);
    }
  }

  Future<void> _load({required bool refresh}) async {
    if (_loading && !refresh) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.ledger.fetchPage(
        after: refresh ? null : _next,
        limit: 25,
      );
      if (!mounted || request != _request) return;
      setState(() {
        final known = refresh
            ? <String, LedgerEntry>{}
            : {for (final entry in _entries) entry.id: entry};
        for (final entry in page.entries) {
          known.putIfAbsent(entry.id, () => entry);
        }
        _entries = known.values.toList(growable: false);
        _next = page.next;
        _loading = false;
      });
    } on Exception {
      if (!mounted || request != _request) return;
      setState(() {
        _error = 'TrackX couldn’t load transactions. Try again.';
        _loading = false;
      });
    }
  }

  Future<void> _details(LedgerEntry entry) async {
    final edit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.kind.label),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                formatRupees(entry.signedPaise),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(entry.wallet.label),
              Text(
                '${reportingDateLabel(entry.occurredAt)} · ${reportingClock(entry.occurredAt)} IST',
              ),
              if (entry.note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(entry.note),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (entry.kind != EntryKind.adjustment &&
              _unconfirmed == null &&
              !widget.blockedByOtherOperation)
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Edit transaction'),
            ),
        ],
      ),
    );
    if (edit == true && mounted) await _edit(entry);
  }

  Future<void> _edit(LedgerEntry? entry) async {
    final retry = _unconfirmed;
    final kind = retry?.kind ?? entry?.kind;
    if (kind == null) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => LedgerDialog(
        kind: kind,
        repository: widget.ledger,
        entry: entry,
        retry: retry,
        onUnconfirmed: (intent) {
          if (!mounted) return;
          widget.onUnconfirmed(intent != null);
          setState(() => _unconfirmed = intent);
        },
      ),
    );
    if (saved == true && mounted) {
      widget.onLedgerChanged();
      await _load(refresh: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_unconfirmed != null)
          TextButton(
            onPressed: () => _edit(null),
            child: const Text('Check the unconfirmed edit'),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _load(refresh: true),
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _entries.length + 1,
              itemBuilder: (context, index) {
                if (index == _entries.length) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: _footer(),
                  );
                }
                final entry = _entries[index];
                return ListTile(
                  key: ValueKey(entry.id),
                  onTap: () => _details(entry),
                  leading: Icon(switch (entry.kind) {
                    EntryKind.credit => Icons.south_west,
                    EntryKind.debit => Icons.north_east,
                    EntryKind.adjustment => Icons.tune,
                  }),
                  title: Text('${entry.kind.label} · ${entry.wallet.label}'),
                  subtitle: Text(
                    '${reportingDateLabel(entry.occurredAt)} · ${reportingClock(entry.occurredAt)}',
                  ),
                  trailing: Text(formatRupees(entry.signedPaise)),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _footer() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(
          semanticsLabel: 'Loading transactions',
        ),
      );
    }
    final error = _error;
    if (error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(error),
          TextButton(
            onPressed: () => _load(refresh: true),
            child: const Text('Try again'),
          ),
        ],
      );
    }
    if (_entries.isEmpty) return const Text('No ledger entries to show yet.');
    if (_next != null) {
      return OutlinedButton(
        onPressed: () => _load(refresh: false),
        child: const Text('Load more'),
      );
    }
    return const SizedBox.shrink();
  }
}
