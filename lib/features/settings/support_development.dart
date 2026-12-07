import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';

/// Centralized developer UPI configuration for voluntary TrackX support.
class UpiSupportConfig {
  const UpiSupportConfig({
    required this.upiId,
    required this.recipientName,
    this.currency = 'INR',
    this.amount = '20.00',
    this.transactionNote = 'Support TrackX Development',
  });

  final String upiId;
  final String recipientName;
  final String currency;
  final String? amount;
  final String transactionNote;
}

/// Verified developer UPI destination for voluntary support contributions.
const UpiSupportConfig trackxUpiSupportConfig = UpiSupportConfig(
  upiId: 'srishanth232007@okicici',
  recipientName: 'Srishanth',
  currency: 'INR',
  amount: '20.00',
  transactionNote: 'Support TrackX Development',
);

/// Launches a validated `upi://pay` URI via Android's intent chooser.
typedef SupportUpiLaunch = Future<void> Function(Uri uri);

/// Typed user-facing failure raised when a UPI payment intent cannot be launched.
class SupportLaunchFailure implements Exception {
  const SupportLaunchFailure(this.message, {this.showFallback = false});

  final String message;
  final bool showFallback;
}

final _upiIdPattern = RegExp(r'^[A-Za-z0-9._-]+@[A-Za-z0-9.-]{2,}$');
final _upiAmountPattern = RegExp(r'^\d+(?:\.\d{1,2})?$');

/// Validates [config] and safely constructs a standard `upi://pay` URI with
/// percent-encoded parameters.
Uri validatedSupportUpiUri(UpiSupportConfig? config) {
  if (config == null) {
    throw const SupportLaunchFailure(
      'UPI support details aren’t configured right now.',
    );
  }
  final pa = config.upiId.trim();
  final pn = config.recipientName.trim();
  final cu = config.currency.trim().toUpperCase();
  final am = config.amount?.trim() ?? '';
  final tn = config.transactionNote.trim();

  if (pa.isEmpty ||
      !_upiIdPattern.hasMatch(pa) ||
      pn.isEmpty ||
      cu != 'INR' ||
      (am.isNotEmpty && !_upiAmountPattern.hasMatch(am))) {
    throw const SupportLaunchFailure(
      'UPI support details aren’t properly configured right now.',
    );
  }

  final params = <String>[
    'pa=${Uri.encodeComponent(pa)}',
    'pn=${Uri.encodeComponent(pn)}',
    'cu=${Uri.encodeComponent(cu)}',
    if (am.isNotEmpty) 'am=${Uri.encodeComponent(am)}',
    if (tn.isNotEmpty) 'tn=${Uri.encodeComponent(tn)}',
  ];
  return Uri.parse('upi://pay?${params.join('&')}');
}

/// Launches [uri] via Android's `ACTION_VIEW` UPI chooser without passing any
/// TrackX account, wallet, or transaction details.
Future<void> openUpiSupportUri(Uri uri) async {
  try {
    await const MethodChannel('trackx/package')
        .invokeMethod<void>('openUpiPayment', uri.toString());
  } on PlatformException catch (error) {
    throw switch (error.code) {
      'no_upi_app' => const SupportLaunchFailure(
        'No compatible UPI app was found on this device. You can copy the UPI ID below instead.',
        showFallback: true,
      ),
      'upi_blocked' => const SupportLaunchFailure(
        'Android prevented opening a UPI app. You can copy the UPI ID below instead.',
        showFallback: true,
      ),
      'invalid_upi_uri' => const SupportLaunchFailure(
        'UPI support details aren’t available right now.',
      ),
      _ => const SupportLaunchFailure(
        'Couldn’t open a UPI app. You can copy the UPI ID below instead.',
        showFallback: true,
      ),
    };
  } on MissingPluginException {
    throw const SupportLaunchFailure(
      'Direct UPI launch isn’t supported on this platform. You can copy the UPI ID below instead.',
      showFallback: true,
    );
  } on TimeoutException {
    throw const SupportLaunchFailure(
      'Couldn’t open a UPI app right now. Try again or copy the UPI ID below.',
      showFallback: true,
    );
  }
}

/// Optional Settings section inviting users to support TrackX via direct UPI.
class SupportDevelopmentSection extends StatefulWidget {
  const SupportDevelopmentSection({
    super.key,
    this.config = trackxUpiSupportConfig,
    this.launch,
    this.now,
    this.cooldown = const Duration(milliseconds: 1200),
  });

  final UpiSupportConfig? config;
  final SupportUpiLaunch? launch;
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

  Future<void> _showFallbackDialog(UpiSupportConfig config) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Support via UPI'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Open any UPI app and pay directly using these details:',
              style: Theme.of(dialogContext).textTheme.bodyMedium,
            ),
            const SizedBox(height: TrackXSpace.m),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(dialogContext)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.all(TrackXSpace.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recipient: ${config.recipientName}',
                      style: Theme.of(dialogContext).textTheme.labelLarge,
                    ),
                    const SizedBox(height: TrackXSpace.xs),
                    SelectableText(
                      config.upiId,
                      style: Theme.of(dialogContext).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: TrackXSpace.s),
            Text(
              'Personal UPI accounts may occasionally be subject to bank or app transfer limits.',
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: config.upiId));
              if (!dialogContext.mounted) return;
              Navigator.of(dialogContext).pop();
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                ..clearSnackBars()
                ..showSnackBar(
                  const SnackBar(content: Text('UPI ID copied to clipboard.')),
                );
            },
            icon: const Icon(Icons.copy_rounded, size: 17),
            label: const Text('Copy UPI ID'),
          ),
        ],
      ),
    );
  }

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
    var showFallback = false;
    try {
      final uri = validatedSupportUpiUri(widget.config);
      await (widget.launch ?? openUpiSupportUri)(uri);
    } on SupportLaunchFailure catch (error) {
      _lastLaunch = null;
      failure = error.message;
      showFallback = error.showFallback;
    } on Exception {
      _lastLaunch = null;
      failure =
          'Couldn’t open a UPI app right now. You can copy the UPI ID instead.';
      showFallback = true;
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _error = failure;
        });
        if (showFallback && widget.config != null) {
          await _showFallbackDialog(widget.config!);
        }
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
