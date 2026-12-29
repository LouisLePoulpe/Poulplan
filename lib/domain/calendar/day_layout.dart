import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../entities/calendar_event.dart';
import 'day.dart';
import 'event_days.dart';

const minutesPerDay = 24 * 60;

/// A timed event placed on a day's time grid.
@immutable
class PositionedEvent {
  const PositionedEvent({
    required this.event,
    required this.startMinute,
    required this.endMinute,
    required this.column,
    required this.columns,
    int? blockStart,
    int? blockEnd,
  }) : blockStart = blockStart ?? startMinute,
       blockEnd = blockEnd ?? endMinute;

  final CalendarEvent event;

  /// Wall-clock minutes after local midnight, clipped to the day.
  final int startMinute;
  final int endMinute;

  /// Same with the travel time before and after the event, clipped to the
  /// day; equal to [startMinute] and [endMinute] without travel.
  final int blockStart;
  final int blockEnd;

  /// Column of the event among the [columns] of its overlap cluster.
  final int column;
  final int columns;
}

typedef _Item = ({
  CalendarEvent event,
  int start,
  int end,
  int blockStart,
  int blockEnd,
});

/// Lays out the timed events of [events] that touch [day] on a 24 h grid.
///
/// Overlapping events are split into side-by-side columns; events shorter
/// than [minMinutes] get that minimum height (also used for overlaps). The
/// travel time counts in the overlaps: a trip that runs into another event
/// is shown next to it, not over it.
List<PositionedEvent> layoutTimedEvents(
  Iterable<CalendarEvent> events,
  Day day,
  LocalTime toLocal, {
  int minMinutes = 15,
}) {
  final items = <_Item>[];
  for (final event in events) {
    if (event.allDay) continue;
    final span = eventDaySpan(event, toLocal);
    if (day.isBefore(span.first) || day.isAfter(span.last)) continue;

    final localStart = toLocal(event.start);
    var start = Day.fromDateTime(localStart) == day
        ? localStart.hour * 60 + localStart.minute
        : 0;
    final localEnd = toLocal(event.end);
    var end = Day.fromDateTime(localEnd) == day
        ? localEnd.hour * 60 + localEnd.minute
        : minutesPerDay;
    // A fall-back change can make the wall-clock end precede the start.
    end = math.max(end, start);
    if (end - start < minMinutes) {
      end = math.min(start + minMinutes, minutesPerDay);
      start = math.min(start, end - minMinutes);
    }
    // No trip on the side where the event continues on another day.
    final travel = event.travelMinutes;
    items.add((
      event: event,
      start: start,
      end: end,
      blockStart: Day.fromDateTime(localStart) == day
          ? math.max(0, start - travel)
          : start,
      blockEnd: Day.fromDateTime(localEnd) == day
          ? math.min(minutesPerDay, end + travel)
          : end,
    ));
  }
  items.sort((a, b) {
    final byStart = a.blockStart.compareTo(b.blockStart);
    if (byStart != 0) return byStart;
    final byLength = b.blockEnd.compareTo(a.blockEnd);
    if (byLength != 0) return byLength;
    return a.event.id.compareTo(b.event.id);
  });

  final result = <PositionedEvent>[];
  var cluster = <({_Item item, int column})>[];
  var columnEnds = <int>[];
  var clusterEnd = -1;

  void flush() {
    for (final c in cluster) {
      result.add(
        PositionedEvent(
          event: c.item.event,
          startMinute: c.item.start,
          endMinute: c.item.end,
          blockStart: c.item.blockStart,
          blockEnd: c.item.blockEnd,
          column: c.column,
          columns: columnEnds.length,
        ),
      );
    }
    cluster = [];
    columnEnds = [];
  }

  for (final item in items) {
    if (item.blockStart >= clusterEnd) flush();
    var column = columnEnds.indexWhere((end) => end <= item.blockStart);
    if (column == -1) {
      column = columnEnds.length;
      columnEnds.add(item.blockEnd);
    } else {
      columnEnds[column] = item.blockEnd;
    }
    cluster.add((item: item, column: column));
    clusterEnd = math.max(clusterEnd, item.blockEnd);
  }
  flush();
  return result;
}

/// Ids of busy timed events overlapping at least one other busy timed event.
///
/// Touching events (one ends when the other starts) do not overlap; free and
/// all-day events never count as conflicts.
Set<String> overlappingEventIds(Iterable<CalendarEvent> events) {
  final timed = events.where((e) => !e.allDay && e.busy).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final overlapping = <String>{};
  final active = <CalendarEvent>[];
  for (final event in timed) {
    active.removeWhere((a) => !a.end.isAfter(event.start));
    if (active.isNotEmpty) {
      overlapping.add(event.id);
      overlapping.addAll(active.map((a) => a.id));
    }
    active.add(event);
  }
  return overlapping;
}
