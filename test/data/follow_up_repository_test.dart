import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/calendar/follow_up.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// « Revenir… » : la suite d'un rendez-vous, un autre jour, sans toucher au
// premier (son historique est gardé).
void main() {
  late AppDatabase db;
  late EventRepository events;
  late tz.Location paris;

  setUpAll(() {
    tzdata.initializeTimeZones();
    paris = tz.getLocation('Europe/Paris');
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    events = EventRepository(db, display: () => paris);
  });

  tearDown(() => db.close());

  (int, int, int, int) dayTime(DateTime instant) {
    final l = tz.TZDateTime.from(instant, paris);
    return (l.month, l.day, l.hour, l.minute);
  }

  // Monday 14 December 2026, 10:00–11:30 in Paris (UTC+1).
  Future<CalendarEvent> garage() => events.create(
    title: 'Garage',
    description: 'Apporter le carnet',
    location: '12 rue des Lilas',
    color: 0xFF2196F3,
    start: DateTime.utc(2026, 12, 14, 9),
    end: DateTime.utc(2026, 12, 14, 10, 30),
    timeZone: 'Europe/Paris',
    reminders: const [30],
  );

  test(
    'the follow-up is created on the chosen day, at the same time',
    () async {
      final first = await garage();
      final next = await events.createFollowUp(
        first,
        Day(2026, 12, 18),
        display: paris,
      );

      expect(next.id, isNot(first.id));
      expect(next.title, 'Garage (2)');
      expect(dayTime(next.start), (12, 18, 10, 0));
      expect(dayTime(next.end), (12, 18, 11, 30));
      expect(next.threadId, first.id);
      expect(next.description, 'Apporter le carnet');
      expect(next.location, '12 rue des Lilas');
      expect(next.color, 0xFF2196F3);
      expect(next.reminders, [30]);

      // The first visit has not moved: its history is kept.
      final stored = await events.findById(first.id);
      expect(stored, first);
    },
  );

  test('a later month and a later visit continue the same chain', () async {
    final first = await garage();
    final second = await events.createFollowUp(
      first,
      Day(2027, 1, 20),
      display: paris,
    );
    expect(dayTime(second.start), (1, 20, 10, 0));

    // From the first visit again, then from the latest one.
    final third = await events.createFollowUp(
      first,
      Day(2027, 2, 3),
      display: paris,
    );
    final fourth = await events.createFollowUp(
      third,
      Day(2027, 3, 3),
      display: paris,
    );
    expect(
      [second.title, third.title, fourth.title],
      ['Garage (2)', 'Garage (3)', 'Garage (4)'],
    );
    expect({second.threadId, third.threadId, fourth.threadId}, {first.id});

    final chain = await events.watchChain(first.id).first;
    expect(chain.map((e) => e.id), [first.id, second.id, third.id, fourth.id]);
    expect(otherLinkedEvents(chain, third).map((e) => e.id), [
      first.id,
      second.id,
      fourth.id,
    ]);
  });

  test('the chain leaves out deleted events', () async {
    final first = await garage();
    final second = await events.createFollowUp(
      first,
      Day(2026, 12, 18),
      display: paris,
    );
    await events.delete(first.id);
    final chain = await events.watchChain(first.id).first;
    expect(chain.map((e) => e.id), [second.id]);
  });

  test('the same day works too (back later in the day)', () async {
    final first = await garage();
    final next = await events.createFollowUp(
      first,
      Day(2026, 12, 14),
      display: paris,
    );
    expect(dayTime(next.start), (12, 14, 10, 0));
    expect(next.title, 'Garage (2)');
  });

  test('an all-day event keeps its number of days', () async {
    final first = await events.create(
      title: 'Salon',
      allDay: true,
      start: DateTime.utc(2026, 12, 14),
      end: DateTime.utc(2026, 12, 16),
      timeZone: 'Europe/Paris',
    );
    final next = await events.createFollowUp(
      first,
      Day(2027, 1, 4),
      display: paris,
    );
    expect(next.allDay, isTrue);
    expect(next.start, DateTime.utc(2027, 1, 4));
    expect(next.end, DateTime.utc(2027, 1, 6));
  });

  test('the follow-up of a weekly occurrence is a single event', () async {
    final series = await events.create(
      title: 'Kiné',
      start: DateTime.utc(2026, 12, 7, 17),
      end: DateTime.utc(2026, 12, 7, 18),
      timeZone: 'Europe/Paris',
      rrule: 'FREQ=WEEKLY',
    );
    final occurrences = await events
        .watchBetween(Day(2026, 12, 14), Day(2026, 12, 14), display: paris)
        .first;
    final occurrence = occurrences.single;
    expect(occurrence.seriesId, series.id);

    final next = await events.createFollowUp(
      occurrence,
      Day(2026, 12, 16),
      display: paris,
    );
    expect(next.rrule, isNull);
    expect(next.seriesId, isNull);
    expect(next.title, 'Kiné (2)');
    expect(next.threadId, series.id);
    expect(dayTime(next.start), (12, 16, 18, 0));
  });

  test('an event in local time stays in local time', () async {
    final first = await events.create(
      title: 'Médicament',
      start: DateTime.utc(2026, 12, 14, 8),
      end: DateTime.utc(2026, 12, 14, 8, 15),
      timeZone: floatingTimeZone,
    );
    final next = await events.createFollowUp(
      first,
      Day(2026, 12, 15),
      display: paris,
    );
    expect(next.isFloating, isTrue);
    final stored = await events.findById(next.id);
    expect(dayTime(stored!.start), (12, 15, 9, 0));
  });

  test('editing a follow-up keeps its link', () async {
    final first = await garage();
    final next = await events.createFollowUp(
      first,
      Day(2026, 12, 18),
      display: paris,
    );
    await events.update(next.copyWith(title: 'Garage : pneus'));
    final stored = await events.findById(next.id);
    expect(stored!.threadId, first.id);
    expect(stored.title, 'Garage : pneus');
  });
}
