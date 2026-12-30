import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_brand.dart';
import '../../app/trackx_theme.dart';
import 'tutorial_controller.dart';
import 'tutorial_models.dart';

const Curve _kSpotlightCurve = Curves.easeInOutCubic;

// Persistent frame callbacks can never be removed, so register exactly once
// and route to the live overlay through a weak reference (no State leak and no
// extra callback per walkthrough start).
WeakReference<_TutorialOverlayState>? _activeOverlay;
bool _frameHookInstalled = false;

void _ensureFrameHook() {
  if (_frameHookInstalled) return;
  _frameHookInstalled = true;
  WidgetsBinding.instance.addPersistentFrameCallback(
    (timeStamp) => _activeOverlay?.target?._onPersistentFrame(timeStamp),
  );
}

class TutorialOverlay extends StatefulWidget {
  const TutorialOverlay({super.key, required this.controller});

  final TutorialController controller;

  @override
  State<TutorialOverlay> createState() => _TutorialOverlayState();
}

class _TutorialOverlayState extends State<TutorialOverlay>
    with TickerProviderStateMixin {
  final GlobalKey _overlayKey = GlobalKey();

  RRect? _fromRRect;
  RRect? _toRRect;
  TutorialStepId? _lastStepId;
  int _measureGeneration = 0;
  bool _isResolvingTarget = false;
  bool _navCooldown = false;
  bool _pendingLiveSync = false;
  int _lastStepIndex = 0;
  bool _forward = true;

  late final AnimationController _rectAnim;
  late final AnimationController _pulseAnim;

  @override
  void initState() {
    super.initState();
    _rectAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 720),
    );
    _pulseAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    widget.controller.addListener(_onControllerChanged);
    _activeOverlay = WeakReference(this);
    _ensureFrameHook();
    _scheduleMeasurement();
  }

  @override
  void didUpdateWidget(covariant TutorialOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _scheduleMeasurement();
    }
  }

  @override
  void dispose() {
    if (_activeOverlay?.target == this) _activeOverlay = null;
    widget.controller.removeListener(_onControllerChanged);
    _rectAnim.dispose();
    _pulseAnim.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final step = widget.controller.currentStep;
    final index = widget.controller.stepIndex;
    if (index != _lastStepIndex) {
      _forward = index > _lastStepIndex;
      _lastStepIndex = index;
    }
    if (!widget.controller.isWalkthroughActive || step == null) {
      _lastStepId = null;
      _fromRRect = null;
      _toRRect = null;
      _isResolvingTarget = false;
      _pulseAnim.stop();
      return;
    }
    if (widget.controller.isInteractiveModalOpen) {
      _pulseAnim.stop();
      return;
    }
    if (step.id != _lastStepId || (_toRRect == null && !step.isModal)) {
      _lastStepId = step.id;
      _scheduleMeasurement();
    }
    _syncPulseAnimation(step);
  }

  void _syncPulseAnimation(TutorialStepDefinition step) {
    if (!mounted) return;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final shouldPulse =
        !disableAnimations &&
        !step.isModal &&
        step.interactionHint != null &&
        widget.controller.isWalkthroughActive &&
        !widget.controller.isInteractiveModalOpen;
    if (shouldPulse) {
      if (!_pulseAnim.isAnimating) {
        unawaited(_playAttentionPulse());
      }
    } else if (_pulseAnim.isAnimating) {
      _pulseAnim.stop();
      _pulseAnim.value = 0;
    }
  }

  Future<void> _playAttentionPulse() async {
    for (var i = 0; i < 2; i++) {
      if (!mounted || !widget.controller.isWalkthroughActive) return;
      try {
        await _pulseAnim.animateTo(
          1.0,
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeInOut,
        );
        if (!mounted || !widget.controller.isWalkthroughActive) return;
        await _pulseAnim.animateTo(
          0.0,
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeInOut,
        );
      } on TickerCanceled {
        return;
      }
    }
  }

  void _onPersistentFrame(Duration _) {
    if (!mounted ||
        _pendingLiveSync ||
        _isResolvingTarget ||
        !widget.controller.isWalkthroughActive ||
        widget.controller.isInteractiveModalOpen) {
      return;
    }
    final step = widget.controller.currentStep;
    final targetId = step?.targetId;
    if (step == null || step.isModal || targetId == null || _toRRect == null) {
      return;
    }
    final targetKey = widget.controller.keyFor(targetId);
    final live = _measureKeyRRect(targetKey, targetId.spotlightRadius);
    if (live == null) return;
    if (!_rrectClose(live, _toRRect!)) {
      _pendingLiveSync = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingLiveSync = false;
        if (!mounted || _isResolvingTarget) return;
        final currentStep = widget.controller.currentStep;
        if (currentStep?.id != step.id) return;
        final refreshed = _measureKeyRRect(targetKey, targetId.spotlightRadius);
        if (refreshed == null || _toRRect == null) return;
        if (_rrectClose(refreshed, _toRRect!)) return;
        setState(() {
          _toRRect = refreshed;
          if (_rectAnim.isCompleted || _rectAnim.value >= 0.99) {
            _fromRRect = refreshed;
          }
        });
      });
    }
  }

  bool _rrectClose(RRect a, RRect b) {
    return (a.left - b.left).abs() < 0.75 &&
        (a.top - b.top).abs() < 0.75 &&
        (a.right - b.right).abs() < 0.75 &&
        (a.bottom - b.bottom).abs() < 0.75 &&
        (a.tlRadiusX - b.tlRadiusX).abs() < 0.5;
  }

  RRect? _currentDisplayedRRect() {
    if (_toRRect == null) return null;
    final t = _kSpotlightCurve.transform(_rectAnim.value);
    return RRect.lerp(_fromRRect ?? _toRRect, _toRRect, t);
  }

  void _scheduleMeasurement() {
    final gen = ++_measureGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || gen != _measureGeneration) return;
      await _resolveTarget(gen);
    });
  }

  Future<void> _resolveTarget(int gen) async {
    final step = widget.controller.currentStep;
    if (step == null || step.isModal || step.targetId == null) {
      if (mounted && gen == _measureGeneration) {
        setState(() {
          _isResolvingTarget = false;
          _fromRRect = _currentDisplayedRRect();
          _toRRect = null;
        });
      }
      return;
    }

    _isResolvingTarget = true;
    final targetId = step.targetId!;
    final targetKey = widget.controller.keyFor(targetId);

    var targetContext = targetKey.currentContext;
    for (var attempt = 0; attempt < 8 && targetContext == null; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (!mounted || gen != _measureGeneration) return;
      targetContext = targetKey.currentContext;
    }
    if (targetContext == null || !targetContext.mounted) {
      if (mounted && gen == _measureGeneration) {
        setState(() {
          _isResolvingTarget = false;
          _fromRRect = null;
          _toRRect = null;
        });
      }
      return;
    }

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    // Only scroll when the target is not already comfortably on screen;
    // scrolling on every step made the page behind the overlay jump.
    if (!_isComfortablyVisible(targetKey)) {
      try {
        await Scrollable.ensureVisible(
          targetContext,
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 450),
          curve: Curves.easeInOutCubic,
          alignment: 0.08,
        );
      } on Exception {
        // Target may not be inside a Scrollable.
      }
    }

    if (!mounted || gen != _measureGeneration) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _measureGeneration) return;
      _isResolvingTarget = false;
      _applyMeasuredRRect(targetKey, targetId.spotlightRadius);
      _syncPulseAnimation(step);
    });
  }

  bool _isComfortablyVisible(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox =
        _overlayKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null ||
        !box.hasSize ||
        overlayBox == null ||
        !overlayBox.hasSize) {
      return false;
    }
    final rect =
        box.localToGlobal(Offset.zero, ancestor: overlayBox) & box.size;
    final top = MediaQuery.paddingOf(context).top + 8;
    final bottom = overlayBox.size.height - 96;
    return rect.top >= top && rect.bottom <= bottom;
  }

  RRect? _measureKeyRRect(GlobalKey? key, double radius) {
    if (key == null) return null;
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox =
        _overlayKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null ||
        !box.hasSize ||
        overlayBox == null ||
        !overlayBox.hasSize) {
      return null;
    }
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlayBox);
    final raw = (topLeft & box.size).inflate(6);
    final clamped = Rect.fromLTRB(
      raw.left.clamp(4.0, math.max(4.0, overlayBox.size.width - 4.0)),
      raw.top.clamp(4.0, math.max(4.0, overlayBox.size.height - 4.0)),
      raw.right.clamp(4.0, math.max(4.0, overlayBox.size.width - 4.0)),
      raw.bottom.clamp(4.0, math.max(4.0, overlayBox.size.height - 4.0)),
    );
    if (clamped.width <= 0 || clamped.height <= 0) return null;
    return RRect.fromRectAndRadius(clamped, Radius.circular(radius));
  }

  void _applyMeasuredRRect(GlobalKey targetKey, double radius) {
    final measured = _measureKeyRRect(targetKey, radius);
    if (measured == null) return;
    if (_toRRect != null && _rrectClose(measured, _toRRect!)) return;

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final currentVisual = _currentDisplayedRRect();
    setState(() {
      _fromRRect = currentVisual ?? measured;
      _toRRect = measured;
    });
    if (disableAnimations) {
      _rectAnim.value = 1.0;
    } else {
      _rectAnim.forward(from: 0);
    }
  }

  void _guardedNav(VoidCallback action) {
    if (_navCooldown) return;
    _navCooldown = true;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 140), () {
        _navCooldown = false;
      }),
    );
    action();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final step = ctrl.currentStep;
        if (!ctrl.isWalkthroughActive || step == null) {
          return const SizedBox.shrink();
        }
        if (ctrl.isInteractiveModalOpen) {
          return const SizedBox.shrink();
        }

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (ctrl.canGoBack) {
              _guardedNav(ctrl.previousStep);
            } else {
              ctrl.skipWalkthrough();
            }
          },
          child: SizedBox.expand(
            key: _overlayKey,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: step.isModal
                  ? _ModalStepOverlay(
                      key: ValueKey('modal-${step.id}'),
                      step: step,
                      onPrimary: step.id == TutorialStepId.welcome
                          ? () => _guardedNav(ctrl.nextStep)
                          : ctrl.finishWalkthrough,
                      onSkip: step.id == TutorialStepId.welcome
                          ? ctrl.skipWalkthrough
                          : null,
                    )
                  : _SpotlightStepOverlay(
                      key: const ValueKey('spotlight'),
                      forward: _forward,
                      step: step,
                      stepNumber: ctrl.stepIndex + 1,
                      totalSteps: ctrl.totalSteps,
                      canGoBack: ctrl.canGoBack,
                      nextLabel: ctrl.isLastCategoryStep ? 'Finish' : 'Next',
                      fromRRect: _fromRRect,
                      toRRect: _toRRect,
                      hasActiveSnackBar: ctrl.hasActiveSnackBar,
                      rectAnimation: _rectAnim,
                      pulseAnimation: _pulseAnim,
                      onBack: () => _guardedNav(ctrl.previousStep),
                      onNext: () => _guardedNav(ctrl.nextStep),
                      onSkip: ctrl.skipWalkthrough,
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _ModalStepOverlay extends StatelessWidget {
  const _ModalStepOverlay({
    super.key,
    required this.step,
    required this.onPrimary,
    this.onSkip,
  });

  final TutorialStepDefinition step;
  final VoidCallback onPrimary;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final isComplete = step.id == TutorialStepId.complete;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return ColoredBox(
      color: Colors.black.withValues(alpha: dark ? 0.72 : 0.56),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(TrackXSpace.gutter),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: TweenAnimationBuilder<double>(
                key: ValueKey(step.id),
                tween: Tween(begin: disableAnimations ? 1.0 : 0.0, end: 1.0),
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                builder: (context, t, child) => Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, (1 - t) * 16),
                    child: child,
                  ),
                ),
                child: FinancePanel(
                  padding: const EdgeInsets.all(TrackXSpace.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: isComplete
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 36,
                                    color: colors.onPrimaryContainer,
                                  )
                                : const TrackXLogo(size: 40),
                          ),
                        ),
                      ),
                      const SizedBox(height: TrackXSpace.l),
                      Text(
                        step.title,
                        style: theme.textTheme.headlineMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: TrackXSpace.s),
                      Text(
                        step.description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: TrackXSpace.xl),
                      FilledButton(
                        onPressed: onPrimary,
                        child: Text(
                          isComplete ? 'Start using TrackX' : 'Start tutorial',
                        ),
                      ),
                      if (onSkip != null) ...[
                        const SizedBox(height: TrackXSpace.s),
                        TextButton(
                          onPressed: onSkip,
                          child: const Text('Skip for now'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpotlightStepOverlay extends StatelessWidget {
  const _SpotlightStepOverlay({
    super.key,
    required this.forward,
    required this.step,
    required this.stepNumber,
    required this.totalSteps,
    required this.canGoBack,
    this.nextLabel = 'Next',
    required this.fromRRect,
    required this.toRRect,
    this.hasActiveSnackBar = false,
    required this.rectAnimation,
    required this.pulseAnimation,
    required this.onBack,
    required this.onNext,
    required this.onSkip,
  });

  final bool forward;
  final TutorialStepDefinition step;
  final int stepNumber;
  final int totalSteps;
  final bool canGoBack;
  final String nextLabel;
  final RRect? fromRRect;
  final RRect? toRRect;
  final bool hasActiveSnackBar;
  final Animation<double> rectAnimation;
  final Animation<double> pulseAnimation;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final disableAnimations = media.disableAnimations;

    return AnimatedBuilder(
      animation: Listenable.merge([rectAnimation, pulseAnimation]),
      builder: (context, _) {
        final t = _kSpotlightCurve.transform(rectAnimation.value);
        final activeRRect = toRRect == null
            ? null
            : RRect.lerp(fromRRect ?? toRRect, toRRect, t);
        final activeRect = activeRRect?.outerRect;
        final screenSize = media.size;
        final safeTop = media.padding.top + TrackXSpace.s;
        final safeBottom = math.max(
          media.padding.bottom + 80.0,
          media.viewInsets.bottom > 0
              ? media.viewInsets.bottom + TrackXSpace.s
              : 0.0,
        );

        final snackBarRect = hasActiveSnackBar
            ? RRect.fromRectAndRadius(
                Rect.fromLTRB(
                  TrackXSpace.gutter,
                  math.max(safeTop, screenSize.height - safeBottom - 116),
                  screenSize.width - TrackXSpace.gutter,
                  math.max(safeTop, screenSize.height - safeBottom),
                ),
                const Radius.circular(TrackXSpace.cardRadius),
              )
            : null;
        final cardSafeBottom = hasActiveSnackBar
            ? safeBottom + 120.0
            : safeBottom;
        final maxBottom = math.max(
          safeTop + 120.0,
          screenSize.height - cardSafeBottom,
        );
        final extraCutouts = <RRect>[?snackBarRect];
        final allCutoutRects = <Rect>[
          ?activeRect,
          if (snackBarRect != null) snackBarRect.outerRect,
        ];

        // Card placement follows the *target* rect (stable), and is tweened
        // as one motion, so it never chases the animating spotlight.
        final layoutRect = toRRect?.outerRect;
        const gap = 12.0;
        final spaceAbove = layoutRect == null
            ? 0.0
            : (layoutRect.top - gap - safeTop).clamp(0.0, screenSize.height);
        final spaceBelow = layoutRect == null
            ? maxBottom - safeTop
            : (maxBottom - (layoutRect.bottom + gap)).clamp(
                0.0,
                screenSize.height,
              );

        // Prefer placing below when there is comfortable room (~230dp),
        // otherwise pick whichever side offers more unobstructed space.
        final placeAbove =
            layoutRect != null && spaceBelow < 230 && spaceAbove > spaceBelow;
        final minCardSpace = math.min(170.0, maxBottom - safeTop);
        final tightBothSides =
            layoutRect != null &&
            spaceBelow < minCardSpace &&
            spaceAbove < minCardSpace;

        final cardTop = layoutRect == null
            ? safeTop
            : placeAbove
            ? safeTop
            : tightBothSides
            ? math.max(safeTop, maxBottom - minCardSpace)
            : math.min(layoutRect.bottom + gap, maxBottom - 1.0);
        final cardBottom = layoutRect != null && placeAbove
            ? (tightBothSides
                  ? math.max(
                      cardSafeBottom,
                      screenSize.height - (safeTop + minCardSpace),
                    )
                  : math.max(
                      cardSafeBottom,
                      screenSize.height - (layoutRect.top - gap),
                    ))
            : cardSafeBottom;
        final availableCardHeight = math.max(
          0.0,
          screenSize.height - cardBottom - cardTop,
        );
        final scrollWholeCard =
            availableCardHeight < 150.0 ||
            MediaQuery.textScalerOf(context).scale(14) > 18;

        final pulseValue = step.interactionHint != null && !disableAnimations
            ? pulseAnimation.value
            : 0.0;

        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _SpotlightPainter(
                    cutout: activeRRect,
                    extraCutouts: extraCutouts,
                    scrimColor: Colors.black.withValues(
                      alpha: dark ? 0.70 : 0.56,
                    ),
                    borderColor: colors.primary,
                    pulse: pulseValue,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: _CutoutPointerBlocker(cutouts: allCutoutRects),
            ),
            TweenAnimationBuilder<_CardPlacement>(
              tween: _CardPlacementTween(
                end: _CardPlacement(
                  cardTop,
                  cardBottom,
                  placeAbove ? 1.0 : -1.0,
                ),
              ),
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 720),
              curve: _kSpotlightCurve,
              builder: (context, place, child) => Positioned(
                left: TrackXSpace.gutter,
                right: TrackXSpace.gutter,
                top: place.top,
                bottom: place.bottom,
                child: Align(
                  alignment: Alignment(0, place.alignY),
                  child: child,
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  color: Colors.transparent,
                  child: FinancePanel(
                    padding: const EdgeInsets.all(14),
                    child: scrollWholeCard
                        ? SingleChildScrollView(
                            child: _buildCardColumn(
                              theme: theme,
                              colors: colors,
                              disableAnimations: disableAnimations,
                              pulseValue: pulseValue,
                              scrollableBody: false,
                              nextLabel: nextLabel,
                            ),
                          )
                        : _buildCardColumn(
                            theme: theme,
                            colors: colors,
                            disableAnimations: disableAnimations,
                            pulseValue: pulseValue,
                            scrollableBody: true,
                            nextLabel: nextLabel,
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCardColumn({
    required ThemeData theme,
    required ColorScheme colors,
    required bool disableAnimations,
    required double pulseValue,
    required bool scrollableBody,
    required String nextLabel,
  }) {
    final body = AnimatedSwitcher(
      duration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 480),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        final incoming = child.key == ValueKey(step.id);
        final dx = (forward ? 1.0 : -1.0) * 0.08;
        final slide = Tween<Offset>(
          begin: Offset(incoming ? dx : -dx, 0),
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: slide,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1).animate(animation),
              child: child,
            ),
          ),
        );
      },
      child: Column(
        key: ValueKey(step.id),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(step.title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            step.description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (step.secondaryNote case final note?) ...[
            const SizedBox(height: 4),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (step.interactionHint case final hint?) ...[
            const SizedBox(height: TrackXSpace.s),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: TrackXSpace.m,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(TrackXSpace.s),
              ),
              child: Row(
                children: [
                  Transform.scale(
                    scale: 1.0 + (0.08 * pulseValue),
                    child: Icon(
                      Icons.touch_app_outlined,
                      size: 16,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: TrackXSpace.s),
                  Expanded(
                    child: Text(
                      hint,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    final animatedBody = body;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TrackXSpace.s,
          runSpacing: 2,
          children: [
            AnimatedSwitcher(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              child: Text(
                'Step $stepNumber of $totalSteps · Sample data',
                key: ValueKey(stepNumber),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: onSkip,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: TrackXSpace.s),
              ),
              child: const Text('Skip tutorial'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        TweenAnimationBuilder<double>(
          tween: Tween<double>(end: stepNumber / totalSteps),
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          builder: (context, progressValue, _) => ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progressValue,
              minHeight: 4,
              backgroundColor: colors.surfaceContainerHigh,
            ),
          ),
        ),
        const SizedBox(height: TrackXSpace.s),
        if (scrollableBody)
          Flexible(child: SingleChildScrollView(child: animatedBody))
        else
          animatedBody,
        const SizedBox(height: TrackXSpace.s),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TrackXSpace.s,
          runSpacing: TrackXSpace.xs,
          children: [
            if (canGoBack)
              OutlinedButton(
                onPressed: onBack,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 38),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Back'),
              )
            else
              const SizedBox.shrink(),
            FilledButton(
              onPressed: onNext,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 38),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(nextLabel),
            ),
          ],
        ),
      ],
    );
  }
}

class _CutoutPointerBlocker extends SingleChildRenderObjectWidget {
  const _CutoutPointerBlocker({required this.cutouts});

  final List<Rect> cutouts;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCutoutPointerBlocker(cutouts);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderCutoutPointerBlocker renderObject,
  ) {
    renderObject.cutouts = cutouts;
  }
}

class _RenderCutoutPointerBlocker extends RenderProxyBox {
  _RenderCutoutPointerBlocker(this.cutouts);

  List<Rect> cutouts;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    for (final rect in cutouts) {
      if (rect.contains(position)) return false;
    }
    if (size.contains(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter({
    required this.cutout,
    this.extraCutouts = const [],
    required this.scrimColor,
    required this.borderColor,
    this.pulse = 0.0,
  });

  final RRect? cutout;
  final List<RRect> extraCutouts;
  final Color scrimColor;
  final Color borderColor;
  final double pulse;

  @override
  void paint(Canvas canvas, Size size) {
    var path = Path()..addRect(Offset.zero & size);
    final all = <RRect>[?cutout, ...extraCutouts];
    if (all.isEmpty) {
      canvas.drawPath(path, Paint()..color = scrimColor);
      return;
    }
    for (final rrect in all) {
      path = Path.combine(
        PathOperation.difference,
        path,
        Path()..addRRect(rrect),
      );
    }
    canvas.drawPath(path, Paint()..color = scrimColor);

    if (pulse > 0.01 && cutout != null) {
      final glowPaint = Paint()
        ..color = borderColor.withValues(alpha: 0.16 * pulse)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0 + (2.0 * pulse);
      canvas.drawRRect(cutout!, glowPaint);
    }

    final borderPaint = Paint()
      ..color = borderColor.withValues(alpha: 0.80 + (0.20 * pulse))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final rrect in all) {
      canvas.drawRRect(rrect, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) =>
      oldDelegate.cutout != cutout ||
      oldDelegate.extraCutouts.length != extraCutouts.length ||
      oldDelegate.scrimColor != scrimColor ||
      oldDelegate.borderColor != borderColor ||
      (oldDelegate.pulse - pulse).abs() > 0.01;
}

class _CardPlacement {
  const _CardPlacement(this.top, this.bottom, this.alignY);

  final double top;
  final double bottom;
  final double alignY;

  static _CardPlacement lerp(_CardPlacement a, _CardPlacement b, double t) =>
      _CardPlacement(
        a.top + (b.top - a.top) * t,
        a.bottom + (b.bottom - a.bottom) * t,
        a.alignY + (b.alignY - a.alignY) * t,
      );

  @override
  bool operator ==(Object other) =>
      other is _CardPlacement &&
      other.top == top &&
      other.bottom == bottom &&
      other.alignY == alignY;

  @override
  int get hashCode => Object.hash(top, bottom, alignY);
}

class _CardPlacementTween extends Tween<_CardPlacement> {
  _CardPlacementTween({super.end});

  @override
  _CardPlacement lerp(double t) => _CardPlacement.lerp(begin!, end!, t);
}
