import 'package:timezone/timezone.dart' as tz;

import '../entities/calendar_event.dart';
import 'day.dart';
import 'event_timing.dart';

// Events in « local time » (see [floatingTimeZone]).
//
// Stored (database, sync, backups): their times are wall-clock times encoded
// as UTC fields — 09:00 is stored as 09:00Z whatever the zone, so no device
// ever shifts them. Shown (everything the repository returns): instants of
// the display zone, so views, reminders and widgets need no special case.

/// Instant of the wall-clock time [wall] (UTC fields) in [zone].
DateTime wallToInstant(DateTime wall, tz.Location zone) => wallTimeToUtc(
  zone,
  Day.fromDateTime(wall),
  wall.hour * 60 + wall.minute,
).add(Duration(seconds: wall.second, milliseconds: wall.millisecond));

/// Wall-clock time of [instant] in [zone], as UTC fields.
DateTime instantToWall(DateTime instant, tz.Location zone) {
  final local = tz.TZDateTime.from(instant, zone);
  return DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
    local.millisecond,
  );
}

/// A stored event as shown in the [display] zone (unchanged unless floating).
CalendarEvent floatingToDisplay(CalendarEvent stored, tz.Location display) {
  if (!stored.isFloating) return stored;
  final original = stored.originalStart;
  return stored.copyWith(
    start: wallToInstant(stored.start, display),
    end: wallToInstant(stored.end, display),
    originalStart: original == null
        ? null
        : () => wallToInstant(original, display),
  );
}

/// A shown event as stored (unchanged unless floating).
CalendarEvent floatingToStore(CalendarEvent shown, tz.Location display) {
  if (!shown.isFloating) return shown;
  final original = shown.originalStart;
  return shown.copyWith(
    start: instantToWall(shown.start, display),
    end: instantToWall(shown.end, display),
    originalStart: original == null
        ? null
        : () => instantToWall(original, display),
  );
}
