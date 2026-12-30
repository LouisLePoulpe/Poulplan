import 'package:flutter/material.dart';
import 'package:poul_commun/poul_commun.dart';

import '../../domain/entities/app_settings.dart';

/// Look of an event, shared by the app and its widgets (Android:
/// widget_day_hour.xml / DayWidgetProvider.kt, KDE: the « Journée »
/// plasmoid): background tinted with the event colour, an outline of that
/// colour, text in the theme's colour.
abstract final class EventStyle {
  static const tintAlpha = 0.20;
  static const borderWidth = 1.8;

  /// Event without a colour nor a category: neither blue nor yellow, which
  /// belong to the family.
  static const defaultColor = PoulSubjects.slate;

  /// Travel time around the event: same box, paler at both ends.
  static const travelTintAlpha = 0.08;

  /// Corners of a part of the box; square where it meets the next part.
  static BorderRadius corners({
    bool joinTop = false,
    bool joinBottom = false,
    double radius = EventStyle.radius,
  }) => BorderRadius.vertical(
    top: Radius.circular(joinTop ? 0 : radius),
    bottom: Radius.circular(joinBottom ? 0 : radius),
  );
  static const radius = 10.0;

  /// In narrow columns and month chips.
  static const smallRadius = 6.0;

  /// Outline of a part of the box, open where it meets the next part.
  static Border outline(
    Color color, {
    bool joinTop = false,
    bool joinBottom = false,
    double width = borderWidth,
  }) {
    final side = BorderSide(color: color, width: width);
    return Border(
      left: side,
      right: side,
      top: joinTop ? BorderSide.none : side,
      bottom: joinBottom ? BorderSide.none : side,
    );
  }

  /// The « now » line, with a dot at its start.
  static const nowColor = Color(0xFFE5352B);

  static Color tint(Color color, Color surface) =>
      Color.alphaBlend(color.withValues(alpha: tintAlpha), surface);

  static Color travelTint(Color color, Color surface) =>
      Color.alphaBlend(color.withValues(alpha: travelTintAlpha), surface);
}

ThemeMode toFlutterThemeMode(AppThemeMode mode) => switch (mode) {
  AppThemeMode.system => ThemeMode.system,
  AppThemeMode.light => ThemeMode.light,
  AppThemeMode.dark => ThemeMode.dark,
};
