import 'package:flutter/material.dart';

import '../../domain/entities/app_settings.dart';

/// Colors from the Poulplan logo.
abstract final class BrandColors {
  static const yellow = Color(0xFFFFE600);
  static const brown = Color(0xFF8F6400);
  static const cream = Color(0xFFFFF6C2);
  static const darkBrown = Color(0xFF2C1E00);
  static const night = Color(0xFF1E1A0E);
}

/// Look of an event, shared by the app and its widgets (Android:
/// widget_day_hour.xml / DayWidgetProvider.kt, KDE: the « Journée »
/// plasmoid): background tinted with the event colour, a bar of that colour
/// on the left, text in the theme's colour.
abstract final class EventStyle {
  static const tintAlpha = 0.25;
  static const barWidth = 3.0;

  /// Travel time around the event: same box, paler at both ends.
  static const travelTintAlpha = 0.11;

  /// Corners of a part of the box; square where it meets the next part.
  static BorderRadius corners({
    bool joinTop = false,
    bool joinBottom = false,
  }) => BorderRadius.vertical(
    top: Radius.circular(joinTop ? 0 : radius),
    bottom: Radius.circular(joinBottom ? 0 : radius),
  );
  static const radius = 6.0;

  /// The « now » line, with a dot at its start.
  static const nowColor = Color(0xFFE53935);

  static Color tint(Color color, Color surface) =>
      Color.alphaBlend(color.withValues(alpha: tintAlpha), surface);

  static Color travelTint(Color color, Color surface) =>
      Color.alphaBlend(color.withValues(alpha: travelTintAlpha), surface);
}

abstract final class AppTheme {
  static ThemeData light() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: BrandColors.yellow,
          brightness: Brightness.light,
        ).copyWith(
          primary: BrandColors.brown,
          onPrimary: Colors.white,
          primaryContainer: BrandColors.yellow,
          onPrimaryContainer: BrandColors.darkBrown,
        );
    return _base(scheme);
  }

  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: BrandColors.yellow,
          brightness: Brightness.dark,
        ).copyWith(
          primary: BrandColors.yellow,
          onPrimary: BrandColors.darkBrown,
          primaryContainer: BrandColors.brown,
          onPrimaryContainer: BrandColors.cream,
        );
    return _base(scheme);
  }

  static ThemeData _base(ColorScheme scheme) => ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      centerTitle: false,
    ),
    // Every destination keeps its label: icons alone are ambiguous.
    navigationBarTheme: const NavigationBarThemeData(
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
    ),
    cardTheme: const CardThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
  );
}

ThemeMode toFlutterThemeMode(AppThemeMode mode) => switch (mode) {
  AppThemeMode.system => ThemeMode.system,
  AppThemeMode.light => ThemeMode.light,
  AppThemeMode.dark => ThemeMode.dark,
};
