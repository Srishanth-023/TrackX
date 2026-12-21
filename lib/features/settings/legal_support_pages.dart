import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_environment.dart';
import '../../app/finance_widgets.dart';
import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import '../../core/app_reliability.dart';

const String kTrackXSupportEmail = 'mecxn.support@gmail.com';

/// Web support page. Temporary local address until the MECXN site is live
/// (then use https://www.mecxn.in/trackx/support; both are allowed natively).
const String kTrackXSupportUrl =
    'http://localhost:3000/utilities/trackx/support';

/// Opens the support page in the device browser. Returns false if it cannot open.
Future<bool> openTrackXSupportPage() async {
  try {
    await const MethodChannel(
      'trackx/package',
    ).invokeMethod<void>('openSupportPage', kTrackXSupportUrl);
    return true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

enum TrackXLegalDocument {
  privacyPolicy('Privacy Policy'),
  termsConditions('Terms & Conditions'),
  financialDisclaimer('Financial Disclaimer');

  const TrackXLegalDocument(this.title);
  final String title;
}

class LegalDocumentPage extends StatelessWidget {
  const LegalDocumentPage({super.key, required this.document});

  final TrackXLegalDocument document;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sections = switch (document) {
      TrackXLegalDocument.privacyPolicy => _privacySections,
      TrackXLegalDocument.termsConditions => _termsSections,
      TrackXLegalDocument.financialDisclaimer => _disclaimerSections,
    };

    return Scaffold(
      appBar: AppBar(title: Text(document.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(TrackXSpace.gutter),
          children: [
            FinanceBanner(
              icon: Icons.verified_user_outlined,
              color: colors.primary,
              child: const Text(
                'TrackX Android · Privacy & support contact: $kTrackXSupportEmail',
              ),
            ),
            const SizedBox(height: TrackXSpace.l),
            for (final (heading, body) in sections) ...[
              FinancePanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(heading, style: theme.textTheme.titleMedium),
                    const SizedBox(height: TrackXSpace.s),
                    Text(body, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
              const SizedBox(height: TrackXSpace.m),
            ],
          ],
        ),
      ),
    );
  }
}

class HelpSupportPage extends StatelessWidget {
  const HelpSupportPage({
    super.key,
    required this.environment,
    this.appVersion,
    this.buildNumber,
    this.onOpenAccountDeletion,
    this.onOpenExport,
  });

  final AppEnvironment? environment;
  final String? appVersion;
  final String? buildNumber;
  final VoidCallback? onOpenAccountDeletion;
  final VoidCallback? onOpenExport;

  String _sanitizedDiagnosticBundle() =>
      TrackXDiagnostics.instance.exportReport(
        environment: environment?.name ?? 'production',
        version: appVersion,
        build: buildNumber,
      );

  void _copySupportSummary(BuildContext context, {required String prefix}) {
    final payload = '$prefix\n\n${_sanitizedDiagnosticBundle()}';
    Clipboard.setData(ClipboardData(text: payload));
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'Sanitized diagnostic summary copied (contains no financial records or credentials).',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Help & support')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(TrackXSpace.gutter),
          children: [
            FinanceBanner(
              icon: Icons.support_agent_outlined,
              color: colors.primary,
              child: const Text('Developer support: $kTrackXSupportEmail'),
            ),
            const SizedBox(height: TrackXSpace.l),
            Text('Support actions', style: theme.textTheme.titleLarge),
            const SizedBox(height: TrackXSpace.s),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.email_outlined),
                    title: const Text('Copy support email'),
                    subtitle: const Text(kTrackXSupportEmail),
                    trailing: const Icon(Icons.copy_rounded),
                    onTap: () {
                      Clipboard.setData(
                        const ClipboardData(text: kTrackXSupportEmail),
                      );
                      ScaffoldMessenger.of(context)
                        ..removeCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('Support email copied.'),
                          ),
                        );
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.bug_report_outlined),
                    title: const Text('Report a bug'),
                    subtitle: const Text(
                      'Copy a sanitized diagnostic report (no balances, notes, email, or UID)',
                    ),
                    trailing: const Icon(Icons.copy_rounded),
                    onTap: () => _copySupportSummary(
                      context,
                      prefix: 'TrackX Bug Report Summary',
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.feedback_outlined),
                    title: const Text('Feedback & suggestions'),
                    subtitle: const Text(
                      'Copy app build metadata to include with your product feedback',
                    ),
                    trailing: const Icon(Icons.copy_rounded),
                    onTap: () => _copySupportSummary(
                      context,
                      prefix: 'TrackX Product Feedback Summary',
                    ),
                  ),
                  if (onOpenExport != null) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.file_download_outlined),
                      title: const Text('Export & encrypted backup'),
                      subtitle: const Text(
                        'Save a CSV/JSON report or encrypted .txbk backup',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: onOpenExport,
                    ),
                  ],
                  if (onOpenAccountDeletion != null) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(
                        Icons.delete_forever_outlined,
                        color: colors.error,
                      ),
                      title: Text(
                        'Delete account',
                        style: TextStyle(color: colors.error),
                      ),
                      subtitle: const Text(
                        'Open the verified account deletion workflow',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: onOpenAccountDeletion,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: TrackXSpace.xl),
            Text(
              'Frequently asked questions',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: TrackXSpace.s),
            for (final (question, answer) in _faqItems) ...[
              Card(
                margin: const EdgeInsets.only(bottom: TrackXSpace.s),
                child: ExpansionTile(
                  title: Text(question, style: theme.textTheme.titleSmall),
                  childrenPadding: const EdgeInsets.fromLTRB(
                    TrackXSpace.l,
                    0,
                    TrackXSpace.l,
                    TrackXSpace.l,
                  ),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [Text(answer, style: theme.textTheme.bodyMedium)],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class AboutTrackXPage extends StatelessWidget {
  const AboutTrackXPage({
    super.key,
    required this.environment,
    this.appVersion,
    this.buildNumber,
  });

  final AppEnvironment? environment;
  final String? appVersion;
  final String? buildNumber;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final versionLabel = appVersion == null
        ? 'Version unavailable'
        : 'Version $appVersion${buildNumber == null ? '' : ' · Build $buildNumber'}';

    return Scaffold(
      appBar: AppBar(title: const Text('About TrackX')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(TrackXSpace.gutter),
          children: [
            FinancePanel(
              child: Row(
                children: [
                  const TrackXLogo(size: 48),
                  const SizedBox(width: TrackXSpace.l),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('TrackX', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text(versionLabel, style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 2),
                        Text(
                          'by MECXN UTILITIES',
                          style: theme.textTheme.bodySmall?.copyWith(
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          environment == AppEnvironment.production
                              ? kTrackXPlayDistribution
                                    ? 'Production · Google Play channel'
                                    : 'Production release'
                              : 'Testing · ${environment?.name ?? 'local'}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: TrackXSpace.xl),
            Text('Legal & notices', style: theme.textTheme.titleLarge),
            const SizedBox(height: TrackXSpace.s),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final doc in TrackXLegalDocument.values) ...[
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(doc.title),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => LegalDocumentPage(document: doc),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                  ],
                  ListTile(
                    leading: const Icon(Icons.article_outlined),
                    title: const Text('Third-party licenses'),
                    subtitle: const Text(
                      'Open-source software and font attributions',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: 'TrackX',
                      applicationVersion: appVersion,
                      applicationIcon: const TrackXLogo(size: 48),
                      applicationLegalese: '© 2026 MECXN UTILITIES',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: TrackXSpace.xl),
            Center(
              child: Text(
                '© 2026 MECXN UTILITIES',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  letterSpacing: 2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const List<(String, String)> _privacySections = [
  (
    'Information stored in your account',
    'When you sign up using Firebase Authentication, TrackX stores your account UID and email address alongside data you explicitly enter: username, nickname, currency (INR), wallet names/icons/balances, manual Credit/Debit/transfer/adjustment transactions, money lent/repayment records, and custom or SIP reminder schedules in Cloud Firestore.',
  ),
  (
    'What TrackX does not access',
    'TrackX does not read your SMS messages, call logs, bank accounts, contacts, location, camera, or microphone. TrackX contains no third-party advertising SDKs or behavioral analytics trackers.',
  ),
  (
    'On-device security storage',
    'Your optional 6-digit Application Lock PIN verifier, biometric Keystore keys, pending transaction retry payload, and device preferences are stored only in Android app-private storage (with Android cloud backup disabled) and are excluded from backups.',
  ),
  (
    'Security & transport',
    'All network traffic with Firebase uses HTTPS/TLS. Production builds enforce Firebase App Check (Play Integrity on Android), Firestore Security Rules scoped strictly to your authenticated UID, and R8 release code hardening.',
  ),
  (
    'Exports, backups & data deletion',
    'CSV, JSON, and encrypted .txbk backups saved via Android Storage Access Framework remain solely in the location you select. You can permanently delete your TrackX account, cloud ledger, reminders, and local security state anytime from Settings → Security and privacy → Delete account.',
  ),
  (
    'Contact & deletion requests',
    'For privacy questions or off-device account deletion requests, email $kTrackXSupportEmail from your registered account email. Instant self-service deletion is always available in Settings → Security and privacy → Delete account.',
  ),
];

const List<(String, String)> _termsSections = [
  (
    'Scope of service',
    'TrackX is a personal INR expense, multi-wallet, debt-note, and reminder organizer provided as a manual record-keeping tool.',
  ),
  (
    'Account accuracy & security',
    'You are responsible for safeguarding your account email, password, Application Lock PIN, and any exported .txbk backup passphrases. Lost backup passphrases cannot be recovered by TrackX.',
  ),
  (
    'Permitted use & service availability',
    'Automated abuse, tampering with security rules, or attempting unauthorized access to other users’ records is prohibited. Cloud availability depends on your internet connection and Firebase service limits.',
  ),
  (
    'Developer contact & governing terms',
    'TrackX is developed and published by MECXN UTILITIES. For support or legal inquiries, contact $kTrackXSupportEmail. You agree to use TrackX solely for lawful personal record-keeping.',
  ),
];

const List<(String, String)> _disclaimerSections = [
  (
    'Manual balance tracking only',
    'TrackX Cash and Digital wallets reflect manual entries you record. TrackX does not connect to banks, UPI providers, mutual funds, or brokerage accounts, and cannot verify real-world bank balances.',
  ),
  (
    'Not financial or investment advice',
    'Analytics summaries, low-balance alerts, debt trackers, and SIP/EMI reminders are organizational aids only and do not constitute financial, tax, legal, or investment advice.',
  ),
  (
    'Voluntary support payments',
    'Any optional UPI contribution made via Support Development is voluntary and does not unlock additional software entitlements or create an advisory relationship.',
  ),
];

const List<(String, String)> _faqItems = [
  (
    'Do Digital wallets connect to my bank or UPI account?',
    'No. Cash and Digital wallets are manually tracked balances so your records stay private and offline-resilient. When you tap Credit, Debit, or Transfer, only your TrackX ledger changes.',
  ),
  (
    'How do I fix a mistaken transaction?',
    'Open Logs and tap the transaction to either Edit details or Reverse (create a linked reversal entry) while preserving an auditable trail and accurate wallet totals.',
  ),
  (
    'What happens if my internet drops while saving a transaction?',
    'TrackX encrypts the pending operation locally using Android Keystore before committing. If confirmation is lost, TrackX prompts you to verify or safely retry using the same idempotent operation ID without double-counting.',
  ),
  (
    'How can I back up or transfer my data?',
    'Go to Settings → Data and storage → Export & backup to create CSV/JSON reports or a passphrase-encrypted .txbk backup file.',
  ),
  (
    'How do I delete my account permanently?',
    'Go to Settings → Security and privacy → Delete account. After reviewing consequences, optionally backing up, verifying Application Lock (if enabled), re-entering your password, and typing DELETE, TrackX removes your cloud records, local security configuration, and authentication account.',
  ),
];
