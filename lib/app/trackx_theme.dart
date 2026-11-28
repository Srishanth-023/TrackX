import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'trackx_typography.dart';

class TrackXColors {
  const TrackXColors(this.dark);

  factory TrackXColors.of(BuildContext context) =>
      TrackXColors(Theme.of(context).brightness == Brightness.dark);

  final bool dark;
  Color get background =>
      dark ? const Color(0xFF171821) : const Color(0xFFF5F5F7);
  Color get credit => dark ? const Color(0xFF80DEA0) : const Color(0xFF147A39);
  Color get creditContainer =>
      dark ? const Color(0xFF243A2F) : const Color(0xFFE6F4EA);
  Color get debit => dark ? const Color(0xFFFFA19F) : const Color(0xFFB91C1C);
  Color get debitContainer =>
      dark ? const Color(0xFF462B31) : const Color(0xFFFCE8E8);
  Color get warning => dark ? const Color(0xFFFFC080) : const Color(0xFF92400E);
  static const hero = Color(0xFF4338CA);
  static const onHero = Colors.white;
  static const heroMuted = Color(0xFFE6E3FF);
}

abstract final class TrackXSpace {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const gutter = 20.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const tap = 48.0;
  static const cardRadius = 16.0;
  static const fieldRadius = 12.0;
}

ThemeData trackxTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final palette = TrackXColors(dark);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: TrackXColors.hero,
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFC4BDFF) : TrackXColors.hero,
        onPrimary: dark ? const Color(0xFF26205B) : Colors.white,
        primaryContainer: dark
            ? const Color(0xFF373064)
            : const Color(0xFFE6E3FF),
        onPrimaryContainer: dark
            ? const Color(0xFFE6E3FF)
            : const Color(0xFF302679),
        surface: dark ? const Color(0xFF21232E) : Colors.white,
        onSurface: dark ? const Color(0xFFEFF0F6) : const Color(0xFF171923),
        onSurfaceVariant: dark
            ? const Color(0xFFB2B7C5)
            : const Color(0xFF636B79),
        surfaceContainerLow: dark ? const Color(0xFF21232E) : Colors.white,
        surfaceContainer: dark
            ? const Color(0xFF292C39)
            : const Color(0xFFEEF0F3),
        surfaceContainerHigh: dark
            ? const Color(0xFF313442)
            : const Color(0xFFEEF0F3),
        outline: dark ? const Color(0xFF9198AC) : const Color(0xFF697180),
        outlineVariant: dark
            ? const Color(0xFF3F4352)
            : const Color(0xFFE5E7EB),
        error: palette.debit,
        errorContainer: palette.debitContainer,
        onErrorContainer: palette.debit,
      );
  final text = TrackXTypography.material(
    scheme.onSurface,
    scheme.onSurfaceVariant,
  );
  final theme = ThemeData(
    colorScheme: scheme,
    fontFamily: TrackXTypography.family,
    fontFamilyFallback: TrackXTypography.fallbackFamilies,
    textTheme: text,
    primaryTextTheme: TrackXTypography.material(
      scheme.onPrimary,
      scheme.onPrimary,
    ),
    scaffoldBackgroundColor: palette.background,
    useMaterial3: true,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
  );
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(TrackXSpace.fieldRadius),
  );
  return theme.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: palette.background,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: trackxSystemBars(theme),
      titleTextStyle: text.titleLarge,
      toolbarTextStyle: text.bodyMedium,
    ),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TrackXSpace.cardRadius),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      labelStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      hintStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      helperStyle: text.bodySmall,
      errorStyle: text.bodySmall?.copyWith(color: scheme.error),
      counterStyle: text.bodySmall,
      border: border,
      enabledBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.outline),
      ),
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: TrackXSpace.l,
        vertical: TrackXSpace.m,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        textStyle: text.labelLarge,
        minimumSize: const Size(0, TrackXSpace.tap),
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        textStyle: text.labelLarge,
        minimumSize: const Size(0, TrackXSpace.tap),
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: text.labelLarge,
        minimumSize: const Size(0, TrackXSpace.tap),
        shape: buttonShape,
      ),
    ),
    chipTheme: theme.chipTheme.copyWith(labelStyle: text.labelMedium),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(textStyle: WidgetStatePropertyAll(text.labelLarge)),
    ),
    dialogTheme: DialogThemeData(
      titleTextStyle: text.headlineSmall,
      contentTextStyle: text.bodyMedium,
    ),
    snackBarTheme: SnackBarThemeData(
      contentTextStyle: text.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.titleMedium,
      subtitleTextStyle: text.bodySmall,
    ),
    dropdownMenuTheme: DropdownMenuThemeData(textStyle: text.bodyLarge),
    popupMenuTheme: PopupMenuThemeData(textStyle: text.bodyMedium),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(TrackXSpace.s),
      ),
      textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 65,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      indicatorColor: scheme.primaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelMedium?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? scheme.onSurface
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
  );
}

SystemUiOverlayStyle trackxSystemBars(ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: theme.colorScheme.surface,
    systemNavigationBarIconBrightness: dark
        ? Brightness.light
        : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}
