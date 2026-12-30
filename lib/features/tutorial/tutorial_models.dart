import 'dart:convert';

import 'package:flutter/material.dart';

enum TutorialFlow { walkthrough, category }

enum TutorialStepId {
  welcome,
  balance,
  wallets,
  credit,
  debit,
  transfer,
  debt,
  analytics,
  logs,
  settings,
  complete,
  catShortcut,
  catSections,
  catCreate,
  catSelectInEntry,
  catManage,
  catAnalytics,
}

enum TutorialTargetId {
  totalBalanceBanner,
  walletsSection,
  categoriesShortcut,
  creditButton,
  debitButton,
  transferButton,
  debtAndReceiveSection,
  categoriesKindTabs,
  categoriesAddButton,
  categoriesManageList,
  analyticsPeriodSelector,
  analyticsCategoriesView,
  analyticsSummaryAndChart,
  logsHistory,
  settingsPersonalize,
}

extension TutorialTargetShape on TutorialTargetId {
  double get spotlightRadius => switch (this) {
    TutorialTargetId.totalBalanceBanner => 22,
    TutorialTargetId.walletsSection => 20,
    TutorialTargetId.categoriesShortcut ||
    TutorialTargetId.creditButton ||
    TutorialTargetId.debitButton ||
    TutorialTargetId.transferButton => 18,
    TutorialTargetId.debtAndReceiveSection => 20,
    TutorialTargetId.categoriesKindTabs ||
    TutorialTargetId.categoriesAddButton => 16,
    TutorialTargetId.categoriesManageList => 16,
    TutorialTargetId.analyticsPeriodSelector ||
    TutorialTargetId.analyticsCategoriesView ||
    TutorialTargetId.analyticsSummaryAndChart => 18,
    TutorialTargetId.logsHistory => 20,
    TutorialTargetId.settingsPersonalize => 20,
  };
}

enum FeatureTutorialId {
  walletsAndBalances,
  categories,
  creditsAndDebits,
  transfers,
  debtAndRepayments,
  analyticsAndLogs,
  notificationsAndSip,
  security,
  exportAndBackup,
}

class TutorialProgress {
  const TutorialProgress({
    this.version = currentVersion,
    this.completed = false,
    this.skipped = false,
    this.activeStepId,
    this.categoryCompleted = false,
    this.categorySkipped = false,
    this.activeCategoryStepId,
    this.seenFeatures = const <String>{},
  });

  static const int currentVersion = 1;

  final int version;
  final bool completed;
  final bool skipped;
  final String? activeStepId;
  final bool categoryCompleted;
  final bool categorySkipped;
  final String? activeCategoryStepId;
  final Set<String> seenFeatures;

  bool get shouldShowFirstRun => !completed && !skipped && activeStepId == null;

  bool get hasInterruptedWalkthrough =>
      !completed && !skipped && activeStepId != null;

  bool get shouldShowCategoryAutoLaunch =>
      !categoryCompleted && !categorySkipped;

  bool get hasInterruptedCategoryTutorial =>
      !categoryCompleted && !categorySkipped && activeCategoryStepId != null;

  TutorialProgress copyWith({
    int? version,
    bool? completed,
    bool? skipped,
    String? Function()? activeStepId,
    bool? categoryCompleted,
    bool? categorySkipped,
    String? Function()? activeCategoryStepId,
    Set<String>? seenFeatures,
  }) => TutorialProgress(
    version: version ?? this.version,
    completed: completed ?? this.completed,
    skipped: skipped ?? this.skipped,
    activeStepId: activeStepId != null ? activeStepId() : this.activeStepId,
    categoryCompleted: categoryCompleted ?? this.categoryCompleted,
    categorySkipped: categorySkipped ?? this.categorySkipped,
    activeCategoryStepId: activeCategoryStepId != null
        ? activeCategoryStepId()
        : this.activeCategoryStepId,
    seenFeatures: seenFeatures ?? this.seenFeatures,
  );

  Map<String, Object?> toJson() => {
    'version': version,
    'completed': completed,
    'skipped': skipped,
    if (activeStepId != null) 'activeStepId': activeStepId,
    if (categoryCompleted) 'categoryCompleted': true,
    if (categorySkipped) 'categorySkipped': true,
    if (activeCategoryStepId != null)
      'activeCategoryStepId': activeCategoryStepId,
    if (seenFeatures.isNotEmpty) 'seenFeatures': seenFeatures.toList()..sort(),
  };

  static TutorialProgress decode(String? raw) {
    if (raw == null || raw.isEmpty) return const TutorialProgress();
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return const TutorialProgress();
      final version = map['version'];
      if (version is! int || version != currentVersion) {
        return const TutorialProgress();
      }
      final seenRaw = map['seenFeatures'];
      final seen = <String>{
        if (seenRaw is List)
          for (final item in seenRaw)
            if (item is String && item.isNotEmpty) item,
      };
      return TutorialProgress(
        version: version,
        completed: map['completed'] == true,
        skipped: map['skipped'] == true,
        activeStepId: map['activeStepId'] as String?,
        categoryCompleted: map['categoryCompleted'] == true,
        categorySkipped: map['categorySkipped'] == true,
        activeCategoryStepId: map['activeCategoryStepId'] as String?,
        seenFeatures: Set<String>.unmodifiable(seen),
      );
    } on Exception {
      return const TutorialProgress();
    }
  }
}

class TutorialStepDefinition {
  const TutorialStepDefinition({
    required this.id,
    required this.title,
    required this.description,
    this.tabIndex,
    this.targetId,
    this.secondaryTargetId,
    this.interactionHint,
    this.secondaryNote,
    this.practiceActionLabel,
  });

  final TutorialStepId id;
  final String title;
  final String description;
  final int? tabIndex;
  final TutorialTargetId? targetId;
  final TutorialTargetId? secondaryTargetId;
  final String? interactionHint;
  final String? secondaryNote;
  final String? practiceActionLabel;

  bool get isModal =>
      id == TutorialStepId.welcome || id == TutorialStepId.complete;

  bool get showsCategoriesOverlay =>
      id == TutorialStepId.catSections ||
      id == TutorialStepId.catCreate ||
      id == TutorialStepId.catManage;
}

class FeatureTutorialContent {
  const FeatureTutorialContent({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.summary,
    required this.points,
  });

  final FeatureTutorialId id;
  final String title;
  final String subtitle;
  final IconData icon;
  final String summary;
  final List<String> points;
}

class QuickStartItem {
  const QuickStartItem({
    required this.title,
    required this.steps,
    required this.icon,
  });

  final String title;
  final String steps;
  final IconData icon;
}

abstract final class TutorialCatalog {
  static List<TutorialStepDefinition> buildWalkthroughSteps({
    required bool multiWallet,
    required bool hasDebts,
    required bool hasCustomReminders,
    required bool hasSecurity,
    required bool hasExport,
    bool hasCategories = true,
  }) {
    final settingsHighlights = <String>[
      if (multiWallet) 'Manage Wallets',
      'Notifications',
      if (hasCustomReminders) 'Custom & SIP reminders',
      if (hasSecurity) 'App Security',
      if (hasExport) 'Export & backup',
    ];
    final settingsNote = settingsHighlights.isEmpty
        ? 'Adjust your appearance, preferences, and account options anytime.'
        : 'Includes ${settingsHighlights.join(', ')}, and Manage Categories.';

    return [
      const TutorialStepDefinition(
        id: TutorialStepId.welcome,
        title: 'Welcome to TrackX',
        description: 'Your money. Your clarity.\nTrack, organize and understand your finances with TrackX.',
      ),
      const TutorialStepDefinition(
        id: TutorialStepId.balance,
        title: 'Your total balance',
        description:
            'See how much money you currently have across all your wallets.',
        tabIndex: 0,
        targetId: TutorialTargetId.totalBalanceBanner,
        interactionHint: 'Try tapping the eye icon to hide or show balances.',
      ),
      TutorialStepDefinition(
        id: TutorialStepId.wallets,
        title: 'Organize your wallets',
        description: 'Keep cash and digital money separate. Balances are manually tracked, not synced from banks.',
        tabIndex: 0,
        targetId: TutorialTargetId.walletsSection,
        secondaryNote: multiWallet
            ? 'Tap Digital to expand, Edit to adjust, or add up to 5 Digital wallets in Manage Wallets.'
            : 'Use Edit to adjust a balance, or add up to 5 Digital wallets in Manage Wallets.',
        interactionHint: multiWallet
            ? 'Try tapping Digital to expand your wallets.'
            : 'Tap Next when you are ready.',
      ),
      TutorialStepDefinition(
        id: TutorialStepId.credit,
        title: 'Recording income',
        description:
            'Received money? Add it to the corresponding wallet using Credit.',
        tabIndex: 0,
        targetId: TutorialTargetId.creditButton,
        secondaryNote: hasCategories
            ? 'Tag credits with categories like Salary or Freelance right inside the form.'
            : null,
        interactionHint: 'Tap Credit to practice a sample entry.',
        practiceActionLabel: 'Try Credit',
      ),
      TutorialStepDefinition(
        id: TutorialStepId.debit,
        title: 'Recording expenses',
        description:
            'Spent money? Record the amount, select the wallet and add a note.',
        tabIndex: 0,
        targetId: TutorialTargetId.debitButton,
        secondaryNote: hasCategories
            ? 'Assign categories like Food or Petrol, or tap Undo right after saving.'
            : 'Made a mistake? Use the Undo action right after saving to reverse it.',
        interactionHint: 'Tap Debit to practice an expense and see Undo.',
        practiceActionLabel: 'Try Debit',
      ),
      const TutorialStepDefinition(
        id: TutorialStepId.transfer,
        title: 'Transferring money',
        description: 'Move money between your wallets without changing your total available balance.',
        tabIndex: 0,
        targetId: TutorialTargetId.transferButton,
        interactionHint: 'Tap Transfer to move funds between Cash and Digital.',
        practiceActionLabel: 'Try Transfer',
      ),
      if (hasDebts)
        const TutorialStepDefinition(
          id: TutorialStepId.debt,
          title: 'Tracking money lent',
          description: 'Lent money to someone? Keep track of what you’re owed and record full or partial repayments.',
          tabIndex: 0,
          targetId: TutorialTargetId.debtAndReceiveSection,
          interactionHint: 'Tap Debt to explore lent records and repayments.',
          practiceActionLabel: 'Open Debt',
        ),
      TutorialStepDefinition(
        id: TutorialStepId.analytics,
        title: 'Understanding Analytics',
        description: 'Understand where your money goes and how your finances change over time.',
        tabIndex: 1,
        targetId: TutorialTargetId.analyticsPeriodSelector,
        secondaryNote: hasCategories
            ? 'Switch periods, filter wallets, or open Categories analytics for breakdowns.'
            : multiWallet
            ? 'Switch reporting periods or filter by individual wallets.'
            : 'Switch between Overview, Monthly, Weekly, and Daily reporting periods.',
        interactionHint: 'Try selecting a different reporting period above.',
      ),
      const TutorialStepDefinition(
        id: TutorialStepId.logs,
        title: 'Exploring Transaction Logs',
        description:
            'Review, search, filter and manage your financial history.',
        tabIndex: 2,
        targetId: TutorialTargetId.logsHistory,
        interactionHint: 'Tap any entry to inspect details or use Edit / Reverse corrections.',
      ),
      TutorialStepDefinition(
        id: TutorialStepId.settings,
        title: 'Personalizing TrackX',
        description: 'Personalize TrackX according to your financial habits.',
        tabIndex: 3,
        targetId: TutorialTargetId.settingsPersonalize,
        secondaryNote: settingsNote,
      ),
      const TutorialStepDefinition(
        id: TutorialStepId.complete,
        title: 'You’re all set!',
        description:
            'Start taking control of your finances, one transaction at a time.',
      ),
    ];
  }

  static const List<FeatureTutorialContent> featureTutorials = [
    FeatureTutorialContent(
      id: FeatureTutorialId.walletsAndBalances,
      title: 'Wallets & balances',
      subtitle: 'Cash, Digital wallets, and manual adjustments',
      icon: Icons.account_balance_wallet_outlined,
      summary: 'TrackX separates physical Cash from up to five Digital wallets so every rupee is accounted for.',
      points: [
        'Balances are manually tracked—TrackX never connects directly to bank accounts.',
        'Tap the Edit icon on any wallet card to record an exact balance adjustment.',
        'Add, rename, reorder, or archive Digital wallets anytime in Manage Wallets.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.categories,
      title: 'Transaction categories',
      subtitle: 'Organize income, expenses, and spending insights',
      icon: Icons.category_outlined,
      summary: 'Group Credits and Debits into clear categories without changing wallet math or past history.',
      points: [
        'Open Categories directly from Home or Settings to manage Debit and Credit sections.',
        'Customize names, icons, colors, and order, or archive unused categories safely.',
        'Explore the Categories tab in Analytics for breakdowns, trends, and category insights.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.creditsAndDebits,
      title: 'Credits & Debits',
      subtitle: 'Fast income and expense recording',
      icon: Icons.swap_vert_rounded,
      summary: 'Record money coming in with Credit and money going out with Debit from the Home dashboard.',
      points: [
        'Choose the target wallet, an optional category, and a note for easier search and analytics later.',
        'Create custom Credit or Debit categories anytime in Manage Categories or right from the selector.',
        'Right after saving a Credit or Debit, tap Undo in the confirmation bar to reverse an accidental entry.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.transfers,
      title: 'Transfers',
      subtitle: 'Move money between wallets',
      icon: Icons.swap_horiz_rounded,
      summary: 'Transfers move funds between Cash and Digital wallets without changing your Total Available balance.',
      points: [
        'Great for ATM withdrawals, cash deposits, or moving funds between UPI and bank accounts.',
        'Transfers appear in Logs with source and destination wallets.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.debtAndRepayments,
      title: 'Debt & repayments',
      subtitle: 'Track money lent to others',
      icon: Icons.handshake_outlined,
      summary: 'Keep a clear record of money you lend so nothing is forgotten.',
      points: [
        'Record a new debt to track the borrower, amount, and wallet used.',
        'Log partial or full repayments as you get paid back—your wallet balance updates automatically.',
        'View your total Money to receive directly on the Home banner.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.analyticsAndLogs,
      title: 'Analytics & Logs',
      subtitle: 'Cash flow trends and transaction history',
      icon: Icons.bar_chart_rounded,
      summary: 'Monitor spending habits in Analytics and audit individual entries in Logs.',
      points: [
        'Explore Overview, Credit, Debit, and Accounts views across General, Daily, Weekly, Monthly, and Yearly periods.',
        'Tap category bars or wallet rows in Analytics to jump directly to filtered Logs.',
        'Search by note or category, filter Logs by category or wallet, and tap any entry to inspect or edit.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.notificationsAndSip,
      title: 'Notifications & SIP reminders',
      subtitle: 'Stay ahead of recurring debits',
      icon: Icons.event_repeat_outlined,
      summary: 'Set reminders for SIPs, EMIs, subscriptions, and daily expense check-ins.',
      points: [
        'Create custom recurring reminders with prefilled amount, wallet, and note.',
        'Tap a reminder notification to open a prefilled Debit entry in one step.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.security,
      title: 'Security',
      subtitle: 'PIN lock, biometrics, and privacy',
      icon: Icons.shield_outlined,
      summary: 'Protect your financial records on your device with a 6-digit PIN and biometric unlock.',
      points: [
        'Configure auto-lock timing and hide app previews in the recent apps switcher.',
        'Use the eye icon on Home to mask balances when sharing your screen.',
      ],
    ),
    FeatureTutorialContent(
      id: FeatureTutorialId.exportAndBackup,
      title: 'Export & backup',
      subtitle: 'Reports and encrypted archives',
      icon: Icons.file_download_outlined,
      summary: 'Export your financial records for personal review or create an encrypted backup.',
      points: [
        'Generate CSV/JSON transaction reports for any date range.',
        'Create passphrase-protected encrypted backups and restore them safely when needed.',
      ],
    ),
  ];

  static FeatureTutorialContent featureById(FeatureTutorialId id) =>
      featureTutorials.firstWhere((item) => item.id == id);

  static const List<QuickStartItem> quickStartItems = [
    QuickStartItem(
      title: 'Record an income or expense',
      steps:
          'Home → Credit or Debit → Enter amount, choose wallet & note → Save.',
      icon: Icons.add_circle_outline_rounded,
    ),
    QuickStartItem(
      title: 'Undo a mistake',
      steps: 'Tap Undo on the confirmation bar, or open Logs → Tap entry → Reverse.',
      icon: Icons.undo_rounded,
    ),
    QuickStartItem(
      title: 'Move money between wallets',
      steps: 'Home → Transfer → Select From and To wallets → Enter amount.',
      icon: Icons.swap_horiz_rounded,
    ),
    QuickStartItem(
      title: 'Track lent money',
      steps: 'Home → Debt → Add record, or tap Money to receive to record repayments.',
      icon: Icons.handshake_outlined,
    ),
    QuickStartItem(
      title: 'Add up to 5 Digital wallets',
      steps: 'Settings → Manage wallets → Add Digital wallet.',
      icon: Icons.account_balance_wallet_outlined,
    ),
    QuickStartItem(
      title: 'Set a SIP or bill reminder',
      steps: 'Settings → Custom & SIP reminders → Add reminder.',
      icon: Icons.event_repeat_outlined,
    ),
  ];

  static List<TutorialStepDefinition> buildCategoryTutorialSteps() => const [
    TutorialStepDefinition(
      id: TutorialStepId.catShortcut,
      title: 'Categories on Home',
      description: 'Open Categories directly from Home whenever you want to organize how income and expenses are grouped.',
      tabIndex: 0,
      targetId: TutorialTargetId.categoriesShortcut,
      interactionHint: 'Tap Categories above or press Next to open Categories.',
    ),
    TutorialStepDefinition(
      id: TutorialStepId.catSections,
      title: 'Credit & Debit sections',
      description: 'Categories are kept separate for Debit expenses and Credit income so analytics never mix cash directions.',
      tabIndex: 0,
      targetId: TutorialTargetId.categoriesKindTabs,
      interactionHint: 'Try switching between Debit and Credit, then tap Next.',
    ),
    TutorialStepDefinition(
      id: TutorialStepId.catCreate,
      title: 'Create a custom category',
      description: 'Tap New debit or New credit to add your own category with a custom name, icon, and color.',
      tabIndex: 0,
      targetId: TutorialTargetId.categoriesAddButton,
      secondaryNote: 'Tutorial additions stay in demo memory and never upload.',
      interactionHint: 'Tap New above to test creating a sample category.',
    ),
    TutorialStepDefinition(
      id: TutorialStepId.catSelectInEntry,
      title: 'Pick a category while recording',
      description: 'Choose a category right inside the Credit or Debit sheet, or create one inline without leaving the form.',
      tabIndex: 0,
      targetId: TutorialTargetId.debitButton,
      interactionHint: 'Tap Debit to test picking a category in demo mode.',
    ),
    TutorialStepDefinition(
      id: TutorialStepId.catManage,
      title: 'Manage existing categories',
      description: 'Rename, customize, drag handles to reorder, or archive old categories while keeping historical records accurate.',
      tabIndex: 0,
      targetId: TutorialTargetId.categoriesManageList,
      interactionHint: 'Try editing or archiving a sample row, then tap Next.',
    ),
    TutorialStepDefinition(
      id: TutorialStepId.catAnalytics,
      title: 'Category analytics',
      description: 'View category distribution charts, ranked comparisons, period deltas, and individual category insights here.',
      tabIndex: 1,
      targetId: TutorialTargetId.analyticsCategoriesView,
      secondaryNote: 'Tap any category card later to jump to filtered Logs.',
      interactionHint: 'Explore the Categories view, then tap Finish.',
    ),
  ];
}
