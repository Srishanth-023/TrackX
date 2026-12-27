import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_environment.dart';
import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import '../../core/format_rupees.dart';
import '../ledger/ledger.dart';
import '../reminders/reminders.dart';

class AccountNotifications {
  const AccountNotifications(this.owner, this.scope);
  final String owner;
  final String scope;
  static const channel = MethodChannel('trackx/notifications');

  Future<T?> call<T>(
    String method, [
    Map<String, Object?> extras = const {},
  ]) async {
    try {
      return await channel.invokeMethod<T>(method, {
        'owner': owner,
        'scope': scope,
        ...extras,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<void> clearAccount() async {
    try {
      await channel.invokeMethod<void>('bind');
    } on MissingPluginException {
      // The host widget runner has no Android notification service.
    } on PlatformException {
      // Authentication teardown must remain available.
    }
  }

  static Future<void> eraseAccount(String uid, String scope) async {
    try {
      await channel.invokeMethod<void>('eraseAccount', {
        'owner': uid,
        'scope': scope,
      });
    } on MissingPluginException {
      // The host widget runner has no Android notification service.
    } on PlatformException {
      // Best-effort local notification/reminder erasure on deletion.
    }
  }
}

class NotificationPreferencesTile extends StatefulWidget {
  const NotificationPreferencesTile({
    super.key,
    required this.service,
    required this.testing,
    this.reminders,
    this.onOpenCustomReminders,
  });
  final AccountNotifications service;
  final bool testing;
  final ReminderRepository? reminders;
  final Future<void> Function()? onOpenCustomReminders;

  @override
  State<NotificationPreferencesTile> createState() =>
      _NotificationPreferencesTileState();
}

class _NotificationPreferencesTileState
    extends State<NotificationPreferencesTile> {
  late Future<Map?> _status = widget.service.call<Map>('status');

  @override
  Widget build(BuildContext context) => FutureBuilder<Map?>(
    future: _status,
    builder: (context, snapshot) => ListTile(
      leading: const Icon(Icons.notifications_outlined),
      title: const Text('Notification preferences'),
      subtitle: Text(
        snapshot.data?['enabled'] != true
            ? 'Off · Manage reminders and alerts'
            : snapshot.data?['allowed'] == true
            ? 'On · Manage reminders and alerts'
            : 'Blocked by Android',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => NotificationSettings(
              service: widget.service,
              testing: widget.testing,
              reminders: widget.reminders,
              onOpenCustomReminders: widget.onOpenCustomReminders,
            ),
          ),
        );
        if (mounted) {
          setState(() => _status = widget.service.call<Map>('status'));
        }
      },
    ),
  );
}

class NotificationSettings extends StatefulWidget {
  const NotificationSettings({
    super.key,
    required this.service,
    required this.testing,
    this.reminders,
    this.onOpenCustomReminders,
  });
  final AccountNotifications service;
  final bool testing;
  final ReminderRepository? reminders;
  final Future<void> Function()? onOpenCustomReminders;

  @override
  State<NotificationSettings> createState() => _NotificationSettingsState();
}

class _NotificationSettingsState extends State<NotificationSettings>
    with WidgetsBindingObserver {
  Map<Object?, Object?>? _prefs;
  int? _activeReminderCount;
  bool _saving = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final state = await widget.service.call<Map<Object?, Object?>>('refresh');
    int? count = _activeReminderCount;
    if (widget.reminders case final repo?) {
      try {
        final list = await repo.fetchReminders();
        count = list.where((r) => !r.isPaused).length;
      } on Exception {
        // Retain prior count if offline/transiently unavailable.
      }
    }
    if (mounted && !_saving) {
      setState(() {
        _prefs = state;
        _activeReminderCount = count;
        _loaded = true;
      });
    }
  }

  bool _on(String key) => _prefs?[key] == true;
  int _number(String key) => _prefs?[key] as int? ?? 0;

  void _feedback(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _save(String key, Object value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final state = await widget.service.call<Map<Object?, Object?>>('save', {
        'key': key,
        'value': value,
      });
      if (!mounted) return;
      if (state == null) {
        _feedback('Android could not save the notification preference.');
        return;
      }
      setState(() => _prefs = state);
      if (key == 'enabled' &&
          value == true &&
          !_on('allowed') &&
          !_on('asked')) {
        await widget.service.call<void>('request');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _toggle(
    String key,
    String title, {
    bool master = false,
    String? subtitle,
  }) => SwitchListTile(
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: _on(key),
    onChanged: !_saving && (master || _on('enabled'))
        ? (value) => _save(key, value)
        : null,
  );

  Widget _time(String key, String title, String category) {
    final minute = _number(key);
    final time = TimeOfDay(hour: minute ~/ 60, minute: minute % 60);
    return ListTile(
      title: Text(title),
      subtitle: Text(time.format(context)),
      trailing: const Icon(Icons.schedule_outlined),
      enabled: _on('enabled') && _on(category) && !_saving,
      onTap: () async {
        final chosen = await showTimePicker(
          context: context,
          initialTime: time,
        );
        if (mounted && chosen != null) {
          await _save(key, chosen.hour * 60 + chosen.minute);
        }
      },
    );
  }

  Widget _choice(
    String key,
    String label,
    String category,
    Map<int, String> options,
  ) => ListTile(
    title: Text(label),
    subtitle: Text(options[_number(key)] ?? '—'),
    trailing: const Icon(Icons.chevron_right),
    enabled: _on('enabled') && _on(category) && !_saving,
    onTap: () async {
      final choice = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(label),
          children: [
            for (final entry in options.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, entry.key),
                child: Text(entry.value),
              ),
          ],
        ),
      );
      if (mounted && choice != null) await _save(key, choice);
    },
  );

  Widget _threshold(String key, String label, String category) => ListTile(
    title: Text(label),
    subtitle: Text(formatRupees(_number(key))),
    trailing: const Icon(Icons.edit_outlined),
    enabled: _on('enabled') && _on(category) && !_saving,
    onTap: () async {
      final paise = await showDialog<int>(
        context: context,
        builder: (_) => _ThresholdDialog(title: label, initial: _number(key)),
      );
      if (mounted && paise != null) await _save(key, paise);
    },
  );

  Widget _group(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: TrackXSpace.l),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: TrackXSpace.s),
        Card(
          margin: EdgeInsets.zero,
          child: Column(children: children),
        ),
      ],
    ),
  );

  Future<void> _preview([String kind = 'daily']) async {
    final posted = await widget.service.call<bool>('preview', {'kind': kind});
    if (mounted && posted != true) {
      _feedback('Enable Android notifications and the preview channel.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications')),
    body: SafeArea(
      child: _prefs == null
          ? Center(
              child: _loaded
                  ? const Text('Android notification settings are unavailable.')
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: const EdgeInsets.all(TrackXSpace.gutter),
              children: [
                _group('General', [
                  _toggle(
                    'enabled',
                    'Enable notifications',
                    master: true,
                    subtitle:
                        'Allow TrackX to send the reminders and alerts you choose.',
                  ),
                  ListTile(
                    leading: const Icon(Icons.notifications_outlined),
                    title: Text(
                      _on('allowed')
                          ? 'Android permission allowed'
                          : 'Android notifications blocked',
                    ),
                    subtitle: (_prefs?['blocked'] as List?)?.isNotEmpty == true
                        ? Text(
                            'Blocked channels: ${(_prefs!['blocked'] as List).join(', ')}',
                          )
                        : null,
                  ),
                  ListTile(
                    title: const Text('Manage system notification settings'),
                    trailing: const Icon(Icons.open_in_new),
                    onTap: () async {
                      await widget.service.call<void>('system');
                      if (mounted) await _refresh();
                    },
                  ),
                ]),
                _group('Daily reminders', [
                  _toggle('daily', 'Daily expense reminder'),
                  _time('dailyTime', 'Reminder time', 'daily'),
                  _choice('snooze', 'Snooze duration', 'daily', const {
                    5: '5 minutes',
                    15: '15 minutes',
                    30: '30 minutes',
                    60: '1 hour',
                    120: '2 hours',
                  }),
                ]),
                if (widget.onOpenCustomReminders case final openCustom?)
                  _group('Custom reminders', [
                    ListTile(
                      leading: const Icon(Icons.event_repeat_outlined),
                      title: const Text('Custom reminders'),
                      subtitle: Text(
                        _activeReminderCount == null
                            ? 'Schedule reminders for SIPs, investments and recurring payments.'
                            : 'Schedule reminders for SIPs, investments and recurring payments. · $_activeReminderCount active',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await openCustom();
                        if (mounted) await _refresh();
                      },
                    ),
                  ]),
                _group('Financial summaries', [
                  _toggle('weekly', 'Weekly summary reminder'),
                  _choice('weeklyDay', 'Weekly reminder day', 'weekly', const {
                    1: 'Monday',
                    2: 'Tuesday',
                    3: 'Wednesday',
                    4: 'Thursday',
                    5: 'Friday',
                    6: 'Saturday',
                    7: 'Sunday',
                  }),
                  _time('weeklyTime', 'Weekly time · India', 'weekly'),
                  _toggle(
                    'monthly',
                    'Monthly summary reminder',
                    subtitle: 'First day of each month',
                  ),
                  _time('monthlyTime', 'Monthly time · India', 'monthly'),
                ]),
                _group('Balance alerts', [
                  _toggle('cash', 'Cash low-balance alert'),
                  _threshold('cashThreshold', 'Cash threshold', 'cash'),
                  _toggle('digital', 'Digital low-balance alert'),
                  _threshold(
                    'digitalThreshold',
                    'Digital threshold',
                    'digital',
                  ),
                ]),
                _group('Application alerts', [
                  if (!widget.testing && !kTrackXPlayDistribution)
                    _toggle('update', 'Application updates'),
                  _toggle('recovery', 'Transaction recovery'),
                ]),
                _group('Privacy', [
                  _toggle(
                    'details',
                    'Show financial details',
                    subtitle: 'Include confirmed balances in expanded alerts.',
                  ),
                  _toggle(
                    'private',
                    'Hide sensitive information on the lock screen',
                  ),
                ]),
                _group('Preview', [
                  const ListTile(
                    leading: TrackXLogo(size: 28),
                    title: Text('TrackX · Preview'),
                    subtitle: Text(
                      'Illustrative notification. No account data.',
                    ),
                  ),
                  ListTile(
                    title: const Text('Send Android preview'),
                    trailing: const Icon(Icons.notifications_active_outlined),
                    enabled: _on('enabled'),
                    onTap: _preview,
                  ),
                  if (kDebugMode && widget.testing)
                    for (final kind in const [
                      'weekly',
                      'monthly',
                      'cash',
                      'digital',
                      'update',
                      'recovery',
                    ])
                      ListTile(
                        title: Text('Preview $kind'),
                        enabled: _on('enabled'),
                        onTap: () => _preview(kind),
                      ),
                ]),
              ],
            ),
    ),
  );
}

class _ThresholdDialog extends StatefulWidget {
  const _ThresholdDialog({required this.title, required this.initial});
  final String title;
  final int initial;

  @override
  State<_ThresholdDialog> createState() => _ThresholdDialogState();
}

class _ThresholdDialogState extends State<_ThresholdDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: (widget.initial / 100).toStringAsFixed(2),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: TextFormField(
        autofocus: true,
        controller: _amount,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Amount (₹)'),
        validator: (value) => (parseRupees(value ?? '') ?? 0) > 0
            ? null
            : 'Enter a valid amount above zero.',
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
            Navigator.pop(context, parseRupees(_amount.text));
          }
        },
        child: const Text('Save'),
      ),
    ],
  );
}
