import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:poul_commun/poul_commun.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../data/links/linked_events.dart';
import '../../../../domain/entities/calendar_event.dart';
import '../../providers/calendar_providers.dart';

const _holidayColor = 0xFFE53935;
const _schoolHolidayColor = 0xFF78909C;
const _birthdayColor = 0xFFD81B60;

/// Same green as the meals of PoulPitance.
const mealColor = PoulSubjects.green;

/// Event color: its own, else its category's, else the common default.
/// Generated events (holidays, birthdays) have fixed colors.
Color eventColor(WidgetRef ref, BuildContext context, CalendarEvent event) {
  switch (event.kind) {
    case EventKind.holiday:
      return const Color(_holidayColor);
    case EventKind.schoolHoliday:
      return const Color(_schoolHolidayColor);
    case EventKind.birthday:
      return const Color(_birthdayColor);
    case EventKind.task:
      return EventStyle.defaultColor;
    case EventKind.meal:
      return mealColor;
    case EventKind.event:
      final categories = ref.watch(categoryColorsProvider);
      return Color(
        event.color ??
            categories[event.categoryId] ??
            EventStyle.defaultColor.toARGB32(),
      );
  }
}

/// Small icon shown before the title of generated or recurring events.
IconData? eventIcon(CalendarEvent event) => switch (event.kind) {
  EventKind.holiday => Icons.flag_outlined,
  EventKind.schoolHoliday => Icons.school_outlined,
  EventKind.birthday => Icons.cake_outlined,
  EventKind.event => event.isRecurring ? Icons.repeat : null,
  EventKind.task || EventKind.meal => null,
};

/// What is done stays where it was, half erased.
class DoneFade extends StatelessWidget {
  const DoneFade(this.event, {super.key, required this.child});

  static const opacity = .5;

  final CalendarEvent event;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      event.done ? Opacity(opacity: opacity, child: child) : child;
}

/// … and crossed out.
TextStyle? doneStyle(CalendarEvent event, TextStyle? style) => event.done
    ? (style ?? const TextStyle()).copyWith(
        decoration: TextDecoration.lineThrough,
        // Not the ink of the theme: it does not show on a dark chip.
        decorationColor: style?.color,
        decorationThickness: 2,
      )
    : style;

/// The octopus of the app an entry comes from, or nothing.
class SourcePoulpe extends StatelessWidget {
  const SourcePoulpe(this.event, {super.key, required this.size});

  final CalendarEvent event;
  final double size;

  @override
  Widget build(BuildContext context) => switch (sourceOf(event)) {
    null => const SizedBox.shrink(),
    final app => Semantics(
      label: app.label,
      image: true,
      excludeSemantics: true,
      child: Poulpe(app, size: size),
    ),
  };
}

Color foregroundOn(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
    ? Colors.white
    : Colors.black;
