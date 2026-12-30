import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tutorial_feature_sheet.dart';
import 'tutorial_models.dart';
import 'tutorial_sandbox.dart';
import 'tutorial_storage.dart';

class TutorialController extends ChangeNotifier {
  TutorialController({
    TutorialStorage? storage,
    this.onNavigateToTab,
    this.onNavigateToAnalyticsCategories,
    this.onCategoryTutorialCompleted,
    this.onSandboxChanged,
  }) : _storage = storage ?? const AndroidTutorialStorage();

  final TutorialStorage _storage;
  final void Function(int tabIndex)? onNavigateToTab;
  final VoidCallback? onNavigateToAnalyticsCategories;
  final VoidCallback? onCategoryTutorialCompleted;
  final VoidCallback? onSandboxChanged;

  final Map<TutorialTargetId, GlobalKey> _targetKeys = {};

  String? _scope;
  String? _uid;
  bool _initialized = false;
  TutorialProgress _progress = const TutorialProgress();

  TutorialFlow _activeFlow = TutorialFlow.walkthrough;
  bool _walkthroughActive = false;
  int _stepIndex = 0;
  List<TutorialStepDefinition> _steps = const [];
  TutorialSandbox? _sandbox;
  bool _interactiveModalOpen = false;
  bool _activeSnackBar = false;
  bool _featureSheetOpen = false;
  bool _disposed = false;

  bool _multiWallet = true;
  bool _hasDebts = true;
  bool _hasCustomReminders = true;
  bool _hasSecurity = true;
  bool _hasExport = true;
  bool _hasCategories = true;

  bool get initialized => _initialized;
  TutorialProgress get progress => _progress;
  TutorialFlow get activeFlow => _activeFlow;
  bool get isWalkthroughActive => _walkthroughActive;
  bool get isCategoryTutorialActive =>
      _walkthroughActive && _activeFlow == TutorialFlow.category;
  bool get shouldAutoLaunchCategoryTutorial =>
      _initialized &&
      !_walkthroughActive &&
      _progress.shouldShowCategoryAutoLaunch;
  bool get isLastCategoryStep =>
      isCategoryTutorialActive && _stepIndex == _steps.length - 1;
  bool get isInteractiveModalOpen => _interactiveModalOpen;
  bool get hasActiveSnackBar => _activeSnackBar;
  TutorialSandbox? get sandbox => _sandbox;

  List<TutorialStepDefinition> get steps => _steps;
  int get stepIndex => _stepIndex;
  int get totalSteps => _steps.length;
  TutorialStepDefinition? get currentStep =>
      _walkthroughActive && _stepIndex >= 0 && _stepIndex < _steps.length
      ? _steps[_stepIndex]
      : null;

  bool get canGoBack => _walkthroughActive && _stepIndex > 0;
  bool get isLastGuidedStep =>
      _walkthroughActive &&
      _activeFlow == TutorialFlow.walkthrough &&
      _stepIndex == _steps.length - 2;

  GlobalKey keyFor(TutorialTargetId id) => _targetKeys.putIfAbsent(
    id,
    () => GlobalKey(debugLabel: 'tut_${id.name}'),
  );

  void configureCapabilities({
    required bool multiWallet,
    required bool hasDebts,
    required bool hasCustomReminders,
    required bool hasSecurity,
    required bool hasExport,
    bool hasCategories = true,
  }) {
    _multiWallet = multiWallet;
    _hasDebts = hasDebts;
    _hasCustomReminders = hasCustomReminders;
    _hasSecurity = hasSecurity;
    _hasExport = hasExport;
    _hasCategories = hasCategories;
  }

  Future<void> bindAccount(String scope, String uid) async {
    if (_scope == scope && _uid == uid && _initialized) return;
    _scope = scope;
    _uid = uid;
    _initialized = false;
    final loaded = await _storage.read(scope, uid);
    if (_disposed || _scope != scope || _uid != uid) return;
    _progress = loaded;
    _initialized = true;

    if (loaded.shouldShowFirstRun) {
      _beginWalkthroughInternal(startAtStepId: TutorialStepId.welcome);
    } else if (loaded.hasInterruptedWalkthrough) {
      final resumeId = TutorialStepId.values
          .where((s) => s.name == loaded.activeStepId)
          .firstOrNull;
      _beginWalkthroughInternal(
        startAtStepId: resumeId ?? TutorialStepId.welcome,
      );
    } else {
      notifyListeners();
    }
  }

  void unbindAccount() {
    _scope = null;
    _uid = null;
    _initialized = false;
    _progress = const TutorialProgress();
    _discardWalkthrough();
    notifyListeners();
  }

  void startWalkthrough({bool skipWelcome = false}) {
    HapticFeedback.selectionClick();
    _beginWalkthroughInternal(
      startAtStepId: skipWelcome
          ? TutorialStepId.balance
          : TutorialStepId.welcome,
    );
  }

  void startCategoryTutorial({int startIndex = 0}) {
    HapticFeedback.selectionClick();
    _activeFlow = TutorialFlow.category;
    _steps = TutorialCatalog.buildCategoryTutorialSteps();
    _stepIndex = startIndex.clamp(0, _steps.length - 1);
    _sandbox = TutorialSandbox(multiWallet: _multiWallet);
    _interactiveModalOpen = false;
    _activeSnackBar = false;
    _walkthroughActive = true;
    _persistStepCheckpoint();
    _syncTabForCurrentStep();
    onSandboxChanged?.call();
    notifyListeners();
  }

  void _beginWalkthroughInternal({required TutorialStepId startAtStepId}) {
    _activeFlow = TutorialFlow.walkthrough;
    _steps = TutorialCatalog.buildWalkthroughSteps(
      multiWallet: _multiWallet,
      hasDebts: _hasDebts,
      hasCustomReminders: _hasCustomReminders,
      hasSecurity: _hasSecurity,
      hasExport: _hasExport,
      hasCategories: _hasCategories,
    );
    final idx = _steps.indexWhere((s) => s.id == startAtStepId);
    _stepIndex = idx >= 0 ? idx : 0;
    _sandbox = TutorialSandbox(multiWallet: _multiWallet);
    _interactiveModalOpen = false;
    _activeSnackBar = false;
    _walkthroughActive = true;
    _persistStepCheckpoint();
    _syncTabForCurrentStep();
    onSandboxChanged?.call();
    notifyListeners();
  }

  void setInteractiveModalOpen(bool open) {
    if (_interactiveModalOpen == open) return;
    _interactiveModalOpen = open;
    notifyListeners();
  }

  void setActiveSnackBar(bool active) {
    if (_activeSnackBar == active) return;
    _activeSnackBar = active;
    notifyListeners();
  }

  void nextStep() {
    if (!_walkthroughActive) return;
    HapticFeedback.selectionClick();
    if (_stepIndex + 1 >= _steps.length) {
      if (_activeFlow == TutorialFlow.category) {
        finishCategoryTutorial();
      } else {
        finishWalkthrough();
      }
      return;
    }
    _stepIndex++;
    _interactiveModalOpen = false;
    _activeSnackBar = false;
    _persistStepCheckpoint();
    _syncTabForCurrentStep();
    notifyListeners();
  }

  void previousStep() {
    if (!_walkthroughActive || _stepIndex <= 0) return;
    HapticFeedback.selectionClick();
    _stepIndex--;
    _interactiveModalOpen = false;
    _activeSnackBar = false;
    _persistStepCheckpoint();
    _syncTabForCurrentStep();
    notifyListeners();
  }

  void skipWalkthrough() {
    if (!_walkthroughActive) return;
    HapticFeedback.lightImpact();
    if (_activeFlow == TutorialFlow.category) {
      _progress = _progress.copyWith(
        categorySkipped: true,
        activeCategoryStepId: () => null,
      );
    } else {
      _progress = _progress.copyWith(skipped: true, activeStepId: () => null);
    }
    _persistProgress();
    _discardWalkthrough();
    onNavigateToTab?.call(0);
    onSandboxChanged?.call();
    notifyListeners();
  }

  void finishCategoryTutorial() {
    if (!_walkthroughActive || _activeFlow != TutorialFlow.category) return;
    HapticFeedback.mediumImpact();
    _progress = _progress.copyWith(
      categoryCompleted: true,
      categorySkipped: false,
      activeCategoryStepId: () => null,
    );
    _persistProgress();
    _discardWalkthrough();
    onNavigateToTab?.call(0);
    onSandboxChanged?.call();
    notifyListeners();
    onCategoryTutorialCompleted?.call();
  }

  void finishWalkthrough() {
    if (!_walkthroughActive) return;
    if (_activeFlow == TutorialFlow.category) {
      finishCategoryTutorial();
      return;
    }
    HapticFeedback.mediumImpact();
    _progress = _progress.copyWith(
      completed: true,
      skipped: false,
      activeStepId: () => null,
    );
    _persistProgress();
    _discardWalkthrough();
    onNavigateToTab?.call(0);
    onSandboxChanged?.call();
    notifyListeners();
  }

  void _discardWalkthrough() {
    _walkthroughActive = false;
    _activeFlow = TutorialFlow.walkthrough;
    _stepIndex = 0;
    _steps = const [];
    _sandbox = null;
    _interactiveModalOpen = false;
    _activeSnackBar = false;
  }

  void _syncTabForCurrentStep() {
    final step = currentStep;
    final tab = step?.tabIndex;
    if (tab != null) {
      onNavigateToTab?.call(tab);
    }
    if (step?.id == TutorialStepId.catAnalytics) {
      onNavigateToAnalyticsCategories?.call();
    }
  }

  void _persistStepCheckpoint() {
    final step = currentStep;
    if (step == null) return;
    if (_activeFlow == TutorialFlow.category) {
      if (!_progress.categoryCompleted && !_progress.categorySkipped) {
        _progress = _progress.copyWith(
          activeCategoryStepId: () => step.id.name,
        );
        _persistProgress();
      }
      return;
    }
    if (step.id == TutorialStepId.complete) {
      _progress = _progress.copyWith(
        completed: true,
        skipped: false,
        activeStepId: () => null,
      );
    } else if (!_progress.completed && !_progress.skipped) {
      _progress = _progress.copyWith(activeStepId: () => step.id.name);
    }
    _persistProgress();
  }

  void _persistProgress() {
    final scope = _scope;
    final uid = _uid;
    if (scope == null || uid == null) return;
    unawaited(_storage.write(scope, uid, _progress));
  }

  bool hasSeenFeature(FeatureTutorialId id) =>
      _progress.seenFeatures.contains(id.name);

  Future<void> maybeShowFeatureTutorial(
    BuildContext context,
    FeatureTutorialId id,
  ) async {
    if (_walkthroughActive || _featureSheetOpen || hasSeenFeature(id)) return;
    if (!context.mounted) return;
    await showFeatureTutorial(context, id, markSeen: true);
  }

  Future<void> showFeatureTutorial(
    BuildContext context,
    FeatureTutorialId id, {
    bool markSeen = true,
  }) async {
    if (_featureSheetOpen || !context.mounted) return;
    _featureSheetOpen = true;
    try {
      if (markSeen && !hasSeenFeature(id)) {
        final nextSeen = {..._progress.seenFeatures, id.name};
        _progress = _progress.copyWith(seenFeatures: nextSeen);
        _persistProgress();
      }
      final content = TutorialCatalog.featureById(id);
      await showFeatureTutorialSheet(context, content);
    } finally {
      _featureSheetOpen = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
