import 'package:flutter/material.dart';
import 'trackx_assets.dart';

abstract final class TrackXTypography {
  static String get family => TrackXAssets.key('Inter');

  // Keep the Indic scripts used in profile names and notes in the app bundle.
  // Flutter resolves other scripts and emoji through the platform fallback.
  static List<String> get fallbackFamilies => [
    TrackXAssets.key('Noto Sans Devanagari'),
    TrackXAssets.key('Noto Sans Tamil'),
  ];

  static TextTheme material(Color foreground, Color supporting) {
    TextStyle style(
      double size,
      double height,
      FontWeight weight, {
      double spacing = 0,
      bool secondary = false,
    }) => TextStyle(
      fontFamily: family,
      fontFamilyFallback: fallbackFamilies,
      fontSize: size,
      height: height,
      fontWeight: weight,
      letterSpacing: spacing,
      color: secondary ? supporting : foreground,
    );

    return TextTheme(
      displayLarge: style(57, 1.12, FontWeight.w600, spacing: -1.6),
      displayMedium: style(45, 1.16, FontWeight.w600, spacing: -1.2),
      displaySmall: style(36, 1.22, FontWeight.w600, spacing: -.9),
      headlineLarge: style(36, 1.18, FontWeight.w600, spacing: -1.15),
      headlineMedium: style(26, 1.24, FontWeight.w600, spacing: -.6),
      headlineSmall: style(22, 1.28, FontWeight.w600, spacing: -.4),
      titleLarge: style(18, 1.36, FontWeight.w600, spacing: -.2),
      titleMedium: style(16, 1.38, FontWeight.w600),
      titleSmall: style(14, 1.42, FontWeight.w600),
      bodyLarge: style(16, 1.5, FontWeight.w400),
      bodyMedium: style(14, 1.43, FontWeight.w400),
      bodySmall: style(12, 1.42, FontWeight.w400, secondary: true),
      labelLarge: style(14, 1.42, FontWeight.w500),
      labelMedium: style(12, 1.36, FontWeight.w500),
      labelSmall: style(11, 1.36, FontWeight.w400, secondary: true),
    );
  }

  static TextStyle financial(TextStyle style) =>
      style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  static TextStyle chartTooltip(TextTheme text, Color color) =>
      financial(text.bodySmall!).copyWith(color: color);
}
