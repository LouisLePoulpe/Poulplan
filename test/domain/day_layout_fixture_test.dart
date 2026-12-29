import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/calendar/day_layout.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Reference cases of the day layout, shared with the Android widget
/// (DayLayoutTest.kt) and the KDE widget (layout_test.mjs) so that the
/// three place events exactly alike. Regenerate after a deliberate change:
/// `UPDATE_FIXTURES=1 flutter test test/domain/day_layout_fixture_test.dart`.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('shared day layout cases match the app layout', () {
    final paris = tz.getLocation('Europe/Paris');
    DateTime at(int m, int d, int h, [int min = 0]) =>
        tz.TZDateTime(paris, 2026, m, d, h, min).toUtc();
    final created = DateTime.utc(2026);
    CalendarEvent ev(
      String id,
      DateTime start,
      DateTime end, {
      int travel = 0,
    }) => CalendarEvent(
      id: id,
      title: id,
      start: start,
      end: end,
      timeZone: 'Europe/Paris',
      travelMinutes: travel,
      createdAt: created,
      updatedAt: created,
    );

    final cases = <({String name, Day day, List<CalendarEvent> events})>[
      (
        name: 'night crossing midnight, from the day before and to the next',
        day: Day(2026, 12, 10),
        events: [
          ev('dodo-veille', at(12, 9, 23), at(12, 10, 8)),
          ev('dodo-soir', at(12, 10, 23), at(12, 11, 8)),
          ev('moto', at(12, 10, 9), at(12, 10, 12)),
        ],
      ),
      (
        name: 'touching events are not side by side',
        day: Day(2026, 12, 10),
        events: [
          ev('a', at(12, 10, 14, 30), at(12, 10, 15, 15)),
          ev('b', at(12, 10, 15, 15), at(12, 10, 16, 15)),
        ],
      ),
      (
        name: 'one overlap group, then a lone event at full width',
        day: Day(2026, 12, 10),
        events: [
          ev('candidature', at(12, 10, 18), at(12, 10, 19)),
          ev('audrey', at(12, 10, 18, 50), at(12, 10, 19, 15)),
          ev('diner', at(12, 10, 19), at(12, 10, 20, 30)),
          ev('messages', at(12, 10, 20, 30), at(12, 10, 21)),
          ev('mail', at(12, 10, 21), at(12, 10, 23)),
        ],
      ),
      (
        name: 'very short events get 15 minutes',
        day: Day(2026, 12, 10),
        events: [
          ev('court', at(12, 10, 10), at(12, 10, 10, 5)),
          ev('fin', at(12, 10, 23, 55), at(12, 11, 0)),
        ],
      ),
      (
        name: 'daylight saving day, wall-clock minutes',
        day: Day(2026, 3, 29),
        events: [ev('dst', at(3, 29, 1, 30), at(3, 29, 3, 30))],
      ),
      (
        name: 'travel time before and after, alone at full width',
        day: Day(2026, 12, 10),
        events: [
          ev('medecin', at(12, 10, 14), at(12, 10, 15), travel: 20),
          ev('apres', at(12, 10, 15, 20), at(12, 10, 16)),
        ],
      ),
      (
        name: 'travel time running into another event goes beside it',
        day: Day(2026, 12, 10),
        events: [
          ev('reunion', at(12, 10, 13), at(12, 10, 13, 50)),
          ev('medecin', at(12, 10, 14), at(12, 10, 15), travel: 20),
        ],
      ),
      (
        name: 'travel time cut at midnight, none where the event continues',
        day: Day(2026, 12, 10),
        events: [
          ev('nuit', at(12, 9, 22), at(12, 10, 6), travel: 30),
          ev('concert', at(12, 10, 20, 30), at(12, 10, 23, 45), travel: 45),
        ],
      ),
    ];

    final json = [
      for (final c in cases)
        {
          'name': c.name,
          'zone': 'Europe/Paris',
          'day': c.day.toString(),
          'events': [
            for (final e in c.events)
              {
                'id': e.id,
                'start': e.start.millisecondsSinceEpoch,
                'end': e.end.millisecondsSinceEpoch,
                if (e.travelMinutes > 0) 'travel': e.travelMinutes,
              },
          ],
          'expected': [
            for (final p in layoutTimedEvents(
              c.events,
              c.day,
              (utc) => tz.TZDateTime.from(utc, paris),
            ))
              {
                'id': p.event.id,
                'start': p.startMinute,
                'end': p.endMinute,
                'blockStart': p.blockStart,
                'blockEnd': p.blockEnd,
                'column': p.column,
                'columns': p.columns,
              },
          ],
        },
    ];
    final text = '${const JsonEncoder.withIndent('  ').convert(json)}\n';
    final file = File('test/fixtures/day_layout_cases.json');
    if (Platform.environment['UPDATE_FIXTURES'] == '1' || !file.existsSync()) {
      file.writeAsStringSync(text);
    }
    expect(file.readAsStringSync(), text);
  });
}
