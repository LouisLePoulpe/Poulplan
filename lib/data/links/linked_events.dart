import 'package:poul_commun/poul_commun.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/calendar/day.dart';
import '../../domain/calendar/floating_time.dart';
import '../../domain/entities/calendar_event.dart';

// Tasks of PoulPoints and meals of PoulPitance, shown among the events. They
// are read in the person's own encrypted space, never stored here: what is
// ticked or deleted there follows, and they are only changed in their app.

const _prefix = 'link:';

/// The same task may be there several times, done on several days: its day
/// tells them apart.
final _dayOfDone = RegExp(r'@\d{4}-\d{2}-\d{2}$');

/// The app an entry of the calendar comes from; null: this one.
PoulApp? sourceOf(CalendarEvent event) => switch (event.kind) {
  EventKind.task => PoulApp.points,
  EventKind.meal => PoulApp.pitance,
  _ => null,
};

/// What to open, in which app, for the entry [id]; null: it is an event.
({PoulApp app, String item})? linkTarget(String id) {
  if (!id.startsWith(_prefix)) return null;
  final rest = id.substring(_prefix.length);
  final cut = rest.indexOf(':');
  final app = cut < 0
      ? null
      : PoulApp.values.asNameMap()[rest.substring(0, cut)];
  return app == null
      ? null
      : (app: app, item: rest.substring(cut + 1).replaceFirst(_dayOfDone, ''));
}

/// [links] between [first] and [last], as entries of the calendar seen from
/// the [display] zone. They keep their wall-clock time everywhere.
List<CalendarEvent> linkedEvents(
  Iterable<FamilyLink> links,
  Day first,
  Day last,
  tz.Location display,
) => [
  for (final link in links)
    if (_kindOf(link.app) case final kind?)
      if (Day.fromDateTime(link.at) case final day
          when !day.isBefore(first) && !day.isAfter(last))
        floatingToDisplay(_event(link, kind, day), display),
];

EventKind? _kindOf(PoulApp app) => switch (app) {
  PoulApp.points => EventKind.task,
  PoulApp.pitance => EventKind.meal,
  _ => null,
};

CalendarEvent _event(FamilyLink link, EventKind kind, Day day) {
  final midnight = day.addDays(1).toUtcMidnight();
  // A task has no length: enough room to read its title, on that day.
  final end = link.at.add(
    Duration(minutes: link.minutes > 0 ? link.minutes : 45),
  );
  return CalendarEvent(
    id:
        '$_prefix${link.app.name}:${link.id}'
        '${link.done ? '@${link.at.toIso8601String().substring(0, 10)}' : ''}',
    title: link.title,
    allDay: !link.hasTime,
    start: link.hasTime ? link.at : day.toUtcMidnight(),
    end: link.hasTime && end.isBefore(midnight) ? end : midnight,
    timeZone: link.hasTime ? floatingTimeZone : 'UTC',
    busy: false,
    kind: kind,
    done: link.done,
    createdAt: link.at,
    updatedAt: link.at,
  );
}
