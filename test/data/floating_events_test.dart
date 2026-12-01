import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/editing/event_draft.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/domain/exchange/ics_export.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// « Heure locale » : un événement qui garde son heure murale dans tous les
// fuseaux (ex. un médicament à 9 h, à Paris comme à New York).
void main() {
  late AppDatabase db;
  late EventRepository events;
  late tz.Location zone;
  late tz.Location paris;
  late tz.Location newYork;

  setUpAll(() {
    tzdata.initializeTimeZones();
    paris = tz.getLocation('Europe/Paris');
    newYork = tz.getLocation('America/New_York');
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    zone = paris;
    events = EventRepository(db, display: () => zone);
  });

  tearDown(() => db.close());

  tz.TZDateTime local(DateTime instant) => tz.TZDateTime.from(instant, zone);
  (int, int, int) dayHour(DateTime instant) {
    final l = local(instant);
    return (l.day, l.hour, l.minute);
  }

  Future<List<CalendarEvent>> between(Day first, Day last) =>
      events.watchBetween(first, last, display: zone).first;

  Future<CalendarEvent> pills({String? rrule}) => events.create(
    title: 'Médicament',
    // 09:00–09:15 in Paris on Wednesday 25 November 2026 (UTC+1).
    start: DateTime.utc(2026, 11, 25, 8),
    end: DateTime.utc(2026, 11, 25, 8, 15),
    timeZone: floatingTimeZone,
    rrule: rrule,
  );

  test(
    'stored as a wall-clock time, shown at that time in every zone',
    () async {
      final created = await pills();
      expect(created.isFloating, isTrue);
      final row = await (db.select(db.events)).getSingle();
      expect(row.timeZone, floatingTimeZone);
      // 09:00 stored as 09:00Z: no device ever shifts it.
      expect(
        row.startUtc,
        DateTime.utc(2026, 11, 25, 9).millisecondsSinceEpoch,
      );

      expect(dayHour((await events.findById(created.id))!.start), (25, 9, 0));
      zone = newYork;
      final there = (await events.findById(created.id))!;
      expect(dayHour(there.start), (25, 9, 0));
      expect(dayHour(there.end), (25, 9, 15));
      final shown = await between(Day(2026, 11, 25), Day(2026, 11, 25));
      expect(shown.map((e) => dayHour(e.start)), [(25, 9, 0)]);
    },
  );

  test('a fixed-zone event still converts (unchanged behaviour)', () async {
    await events.create(
      title: 'Rendez-vous à Paris',
      start: DateTime.utc(2026, 11, 25, 8),
      end: DateTime.utc(2026, 11, 25, 9),
      timeZone: 'Europe/Paris',
    );
    zone = newYork;
    final shown = await between(Day(2026, 11, 25), Day(2026, 11, 25));
    expect(shown.map((e) => dayHour(e.start)), [(25, 3, 0)]);
  });

  test('a daily series repeats at 09:00, across DST and zones', () async {
    await events.create(
      title: 'Médicament',
      // 09:00 in Paris on Saturday 24 October 2026 (UTC+2, DST ends on 25th).
      start: DateTime.utc(2026, 10, 24, 7),
      end: DateTime.utc(2026, 10, 24, 7, 15),
      timeZone: floatingTimeZone,
      rrule: 'FREQ=DAILY',
    );
    final paris = await between(Day(2026, 10, 24), Day(2026, 10, 26));
    expect(paris.map((e) => dayHour(e.start)), [
      (24, 9, 0),
      (25, 9, 0),
      (26, 9, 0),
    ]);
    zone = newYork; // DST ends there on 1 November.
    final there = await between(Day(2026, 10, 31), Day(2026, 11, 2));
    expect(there.map((e) => dayHour(e.start)), [
      (31, 9, 0),
      (1, 9, 0),
      (2, 9, 0),
    ]);
  });

  test('a modified occurrence stays matched after a zone change', () async {
    await pills(rrule: 'FREQ=DAILY');
    final second = (await between(Day(2026, 11, 26), Day(2026, 11, 26))).single;
    await events.saveOccurrence(
      second.copyWith(
        title: 'Médicament (double dose)',
        start: second.start.add(const Duration(hours: 1)),
        end: second.end.add(const Duration(hours: 1)),
      ),
      SeriesScope.thisOccurrence,
    );
    for (final location in [paris, newYork, tz.getLocation('Asia/Tokyo')]) {
      zone = location;
      final shown = await between(Day(2026, 11, 25), Day(2026, 11, 27));
      expect(shown.map((e) => (e.title, dayHour(e.start))), [
        ('Médicament', (25, 9, 0)),
        ('Médicament (double dose)', (26, 10, 0)),
        ('Médicament', (27, 9, 0)),
      ], reason: location.name);
    }
    // Reopening the occurrence finds the override, not a new copy.
    zone = newYork;
    final override = (await between(
      Day(2026, 11, 26),
      Day(2026, 11, 26),
    )).single;
    final found = (await events.findDisplayed(override.id))!;
    expect(found.title, 'Médicament (double dose)');
    expect(found.isFloating, isTrue);
  });

  test('a deleted occurrence stays deleted in another zone', () async {
    await pills(rrule: 'FREQ=DAILY');
    final second = (await between(Day(2026, 11, 26), Day(2026, 11, 26))).single;
    await events.deleteOccurrence(second, SeriesScope.thisOccurrence);
    zone = newYork;
    final shown = await between(Day(2026, 11, 25), Day(2026, 11, 27));
    expect(shown.map((e) => e.start.day), [25, 27]);
  });

  test(
    'switching a series to local time keeps its overrides matched',
    () async {
      final master = await events.create(
        title: 'Médicament',
        start: DateTime.utc(2026, 11, 25, 8),
        end: DateTime.utc(2026, 11, 25, 8, 15),
        timeZone: 'Europe/Paris',
        rrule: 'FREQ=DAILY',
      );
      final second = (await between(
        Day(2026, 11, 26),
        Day(2026, 11, 26),
      )).single;
      await events.saveOccurrence(
        second.copyWith(title: 'Modifié'),
        SeriesScope.thisOccurrence,
      );
      await events.update(master.copyWith(timeZone: floatingTimeZone));
      zone = newYork;
      final shown = await between(Day(2026, 11, 25), Day(2026, 11, 27));
      expect(shown.map((e) => (e.title, dayHour(e.start))), [
        ('Médicament', (25, 9, 0)),
        ('Modifié', (26, 9, 0)),
        ('Médicament', (27, 9, 0)),
      ]);
      // And back to a fixed zone (New York, where the device now is).
      final now = (await events.findById(master.id))!;
      await events.update(now.copyWith(timeZone: 'America/New_York'));
      zone = paris;
      final back = await between(Day(2026, 11, 25), Day(2026, 11, 27));
      expect(back.map((e) => (e.title, dayHour(e.start))), [
        ('Médicament', (25, 15, 0)),
        ('Modifié', (26, 15, 0)),
        ('Médicament', (27, 15, 0)),
      ]);
    },
  );

  test('switching to local time abroad keeps the series\' wall time', () async {
    // A Paris series at 09:00 with a modified occurrence…
    final master = await events.create(
      title: 'Médicament',
      start: DateTime.utc(2026, 11, 25, 8),
      end: DateTime.utc(2026, 11, 25, 8, 15),
      timeZone: 'Europe/Paris',
      rrule: 'FREQ=DAILY',
    );
    final second = (await between(Day(2026, 11, 26), Day(2026, 11, 26))).single;
    await events.saveOccurrence(
      second.copyWith(title: 'Modifié'),
      SeriesScope.thisOccurrence,
    );
    // …switched to local time from New York, as the editor does it: same
    // wall-clock time (09:00), now read in the device's zone.
    zone = newYork;
    final draft = EventDraft.fromEvent(
      (await events.findById(master.id))!,
      displayZone: 'America/New_York',
    );
    expect((draft.timeZone, draft.startMinute), ('Europe/Paris', 9 * 60));
    draft
      ..floating = true
      ..timeZone = 'America/New_York';
    await events.update(draft.applyTo((await events.findById(master.id))!));
    for (final location in [newYork, tz.getLocation('Asia/Tokyo'), paris]) {
      zone = location;
      final shown = await between(Day(2026, 11, 25), Day(2026, 11, 27));
      expect(shown.map((e) => (e.title, dayHour(e.start))), [
        ('Médicament', (25, 9, 0)),
        ('Modifié', (26, 9, 0)),
        ('Médicament', (27, 9, 0)),
      ], reason: location.name);
    }
  });

  test('editor: a local-time event is edited in the device zone', () async {
    final created = await pills();
    zone = newYork;
    final shown = (await events.findById(created.id))!;
    final draft = EventDraft.fromEvent(shown, displayZone: 'America/New_York');
    expect(draft.floating, isTrue);
    expect(draft.timeZone, 'America/New_York');
    expect((draft.startMinute, draft.endMinute), (9 * 60, 9 * 60 + 15));
    draft.startMinute = 8 * 60;
    final saved = draft.applyTo(shown);
    expect(saved.timeZone, floatingTimeZone);
    await events.update(saved);
    zone = paris;
    expect(dayHour((await events.findById(created.id))!.start), (25, 8, 0));
    // Turning the option off anchors the event in the device's zone.
    draft.floating = false;
    expect(draft.applyTo(shown).timeZone, 'America/New_York');
    // All-day events ignore the option (they are always floating).
    draft
      ..floating = true
      ..allDay = true;
    expect(draft.applyTo(shown).isFloating, isFalse);
  });

  test('ICS export writes a floating time (no TZID, no Z)', () async {
    await pills(rrule: 'FREQ=DAILY;UNTIL=20261130');
    final rows = await db.select(db.events).get();
    final text = exportIcs(
      rows.map(EventRepository.rowToEvent).toList(),
      now: DateTime.utc(2026, 12, 1),
    );
    expect(text, contains('DTSTART:20261125T090000\r\n'));
    expect(text, contains('DTEND:20261125T091500\r\n'));
    expect(text, contains('UNTIL=20261130T235959'));
    expect(text, isNot(contains('TZID=floating')));
  });
}
