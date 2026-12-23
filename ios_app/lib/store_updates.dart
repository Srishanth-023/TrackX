import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:trackx/features/settings/app_updates.dart';

class IosStoreUpdates extends StatefulWidget {
  const IosStoreUpdates({super.key});

  @override
  State<IosStoreUpdates> createState() => _IosStoreUpdatesState();
}

class _IosStoreUpdatesState extends State<IosStoreUpdates> {
  static const id = String.fromEnvironment('TRACKX_IOS_APP_STORE_ID');
  static const channel = MethodChannel('trackx/package');
  bool checking = false;
  String status = 'Checking availability…';
  String? installed;
  String? latest;
  DateTime? lastCheck;

  @override
  void initState() {
    super.initState();
    _check();
  }

  int compare(StableVersion a, StableVersion b) {
    final values = [
      a.major.compareTo(b.major),
      a.minor.compareTo(b.minor),
      a.patch.compareTo(b.patch),
    ];
    return values.firstWhere((value) => value != 0, orElse: () => 0);
  }

  Future<void> _check() async {
    if (checking) return;
    final now = DateTime.now();
    if (lastCheck != null &&
        now.difference(lastCheck!) < const Duration(minutes: 1)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Showing the latest check. Try again in a minute.'),
        ),
      );
      return;
    }
    setState(() {
      checking = true;
      latest = null;
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    String outcome;
    String? available;
    try {
      final package = await channel.invokeMapMethod<String, String>('version');
      installed = package?['version'];
      if (package?['stream'] != 'production' ||
          !RegExp(r'^[0-9]+$').hasMatch(id)) {
        outcome = 'App Store listing is not configured for this build.';
      } else {
        final uri = Uri.https('itunes.apple.com', '/lookup', {
          'id': id,
          'country': 'in',
          'entity': 'software',
        });
        final req = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 10));
        req.followRedirects = false;
        final response = await req.close().timeout(const Duration(seconds: 10));
        if (response.statusCode != 200) throw const FormatException();
        final body = <int>[];
        await for (final chunk in response.timeout(
          const Duration(seconds: 10),
        )) {
          if (body.length + chunk.length > 262144) {
            throw const FormatException();
          }
          body.addAll(chunk);
        }
        final decoded = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
        final results = decoded['results'] as List;
        final item = results.single as Map<String, dynamic>;
        if (item['bundleId'] != package?['bundleId'] ||
            item['trackId'].toString() != id) {
          throw const FormatException();
        }
        final local = stableVersion(installed);
        final remote = stableVersion(item['version']);
        if (local == null || remote == null) throw const FormatException();
        if (compare(remote, local) > 0) {
          available = item['version'] as String;
          outcome = 'Update available';
        } else {
          outcome = 'You’re up to date';
        }
        lastCheck = DateTime.now();
      }
    } on Exception {
      outcome = 'Couldn’t verify the App Store release. Try again later.';
    } finally {
      client.close(force: true);
    }
    if (!mounted) return;
    setState(() {
      status = outcome;
      latest = available;
      checking = false;
    });
  }

  Future<void> _open() async {
    try {
      await channel.invokeMethod<void>(
        'openAppStore',
        'https://apps.apple.com/app/id$id',
      );
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t open the App Store.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('App updates', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(checking ? 'Checking for updates…' : status),
              ),
              if (installed != null) Text('Installed $installed'),
              if (latest != null) ...[
                Text('Available $latest'),
                FilledButton(
                  onPressed: _open,
                  child: const Text('Open App Store'),
                ),
              ],
              TextButton(
                onPressed: checking ? null : _check,
                child: Text(checking ? 'Checking…' : 'Check for updates'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}
