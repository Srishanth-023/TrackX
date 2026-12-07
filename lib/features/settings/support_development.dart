import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';

/// Verified Buy Me a Coffee creator page URL for voluntary developer support.
const String trackxCreatorSupportUrl = 'https://buymeacoffee.com/srishanth23';

/// Launches an external HTTPS support URL in the device browser.
typedef SupportExternalLaunch = Future<void> Function(Uri uri);

/// Typed user-facing failure raised when the support page cannot be opened.
class SupportLaunchFailure implements Exception {
  const SupportLaunchFailure(this.message);

  final String message;
}

final _supportSlug = RegExp(r'^/[A-Za-z0-9_.-]+/?$');

/// Validates [rawUrl] as a strict HTTPS Buy Me a Coffee creator profile URI
/// with no credentials, query parameters, fragments, or non-standard ports.
Uri validatedSupportUri(String? rawUrl) {
  final trimmed = rawUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    throw const SupportLaunchFailure(
      'The support link isn’t configured right now.',
    );
  }
  final uri = Uri.tryParse(trimmed);
  final host = uri?.host.toLowerCase();
  final validHost =
      host == 'buymeacoffee.com' || host == 'www.buymeacoffee.com';
  if (uri == null ||
      uri.scheme != 'https' ||
      !validHost ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 443) ||
      uri.hasQuery ||
      uri.hasFragment ||
      !_supportSlug.hasMatch(uri.path)) {
    throw const SupportLaunchFailure(
      'The support link isn’t available right now.',
    );
  }
  return uri;
}

/// Opens [uri] externally via Android's `ACTION_VIEW` intent without sharing any
/// TrackX account, financial, or telemetry data.
Future<void> openExternalSupportUri(Uri uri) async {
  try {
    await const MethodChannel('trackx/package')
        .invokeMethod<void>('openSupportPage', uri.toString());
  } on PlatformException catch (error) {
    throw SupportLaunchFailure(switch (error.code) {
      'no_browser' => 'No browser app is available to open the support page.',
      'browser_blocked' => 'Android prevented opening the external browser. Check app permissions and try again.',
      'invalid_support_url' => 'The support link isn’t available right now.',
      _ => 'Couldn’t open the support page. Check your browser settings and try again.',
    });
  } on MissingPluginException {
    throw const SupportLaunchFailure(
      'Couldn’t open the support page on this device.',
    );
  } on TimeoutException {
    throw const SupportLaunchFailure(
      'Couldn’t open the support page right now. Try again.',
    );
  }
}

/// Optional Settings section inviting users to support TrackX via Buy Me a Coffee.
class SupportDevelopmentSection extends StatefulWidget {
  const SupportDevelopmentSection({
    super.key,
    this.url = trackxCreatorSupportUrl,
    this.launch,
    this.now,
    this.cooldown = const Duration(milliseconds: 1200),
  });

  final String? url;
  final SupportExternalLaunch? launch;
  final DateTime Function()? now;
  final Duration cooldown;

  @override
  State<SupportDevelopmentSection> createState() =>
      _SupportDevelopmentSectionState();
}

class _SupportDevelopmentSectionState extends State<SupportDevelopmentSection> {
  static const _brandYellow = Color(0xFFFFDD00);
  static const _brandInk = Color(0xFF171923);

  bool _opening = false;
  DateTime? _lastLaunch;
  String? _error;

  Future<void> _openSupport() async {
    final currentNow = (widget.now ?? DateTime.now)();
    final recent =
        _lastLaunch != null &&
        currentNow.difference(_lastLaunch!) < widget.cooldown;
    if (_opening || recent) return;

    setState(() {
      _opening = true;
      _error = null;
      _lastLaunch = currentNow;
    });

    String? failure;
    try {
      final uri = validatedSupportUri(widget.url);
      await (widget.launch ?? openExternalSupportUri)(uri);
    } on SupportLaunchFailure catch (error) {
      _lastLaunch = null;
      failure = error.message;
    } on Exception {
      _lastLaunch = null;
      failure = 'Couldn’t open the support page. Check your browser settings and try again.';
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _error = failure;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: TrackXSpace.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FinanceHeading('Support development'),
          const SizedBox(height: TrackXSpace.s),
          FinancePanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FinanceIcon(
                      Icons.local_cafe_outlined,
                      color: dark ? _brandYellow : const Color(0xFF7A5A00),
                      background: dark
                          ? const Color(0xFF3E351A)
                          : const Color(0xFFFFF7CC),
                    ),
                    const SizedBox(width: TrackXSpace.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              'Enjoying TrackX?',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          const SizedBox(height: TrackXSpace.xs),
                          Text(
                            'Help keep TrackX free and support its continued development.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_error case final message?) ...[
                  const SizedBox(height: TrackXSpace.m),
                  Semantics(
                    liveRegion: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(
                          TrackXSpace.fieldRadius,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(TrackXSpace.s),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.error_outline,
                              size: 18,
                              color: colors.onErrorContainer,
                            ),
                            const SizedBox(width: TrackXSpace.s),
                            Expanded(
                              child: Text(
                                message,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: TrackXSpace.m),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _brandYellow,
                    foregroundColor: _brandInk,
                    disabledBackgroundColor: dark
                        ? const Color(0xFF695E24)
                        : const Color(0xFFF3E48B),
                    disabledForegroundColor: _brandInk,
                    minimumSize: const Size(double.infinity, TrackXSpace.tap),
                    shape: buttonShape,
                    textStyle: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: _opening ? null : _openSupport,
                  icon: const Icon(Icons.local_cafe_outlined, size: 19),
                  label: Text(_opening ? 'Opening…' : 'Buy me a coffee'),
                ),
                const SizedBox(height: TrackXSpace.s),
                Text(
                  'Entirely optional. Every contribution is appreciated.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
