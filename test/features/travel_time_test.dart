import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:poulplan/app.dart';
import 'package:poulplan/core/time/device_time_zone.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/data/sync/entity_codecs.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/domain/widgets/widget_snapshot.dart';
import 'package:poulplan/features/calendar/providers/calendar_providers.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  late AppDatabase db;
  late EventRepository events;

  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('fr');
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    events = EventRepository(db);
  });
  tearDown(() => db.close());

  Future<CalendarEvent> doctor({int travel = 0}) => events.create(
    title: 'Médecin',
    start: DateTime.utc(2026, 11, 3, 10),
    end: DateTime.utc(2026, 11, 3, 11),
    timeZone: 'UTC',
    travelMinutes: travel,
  );

  Future<void> pumpDay(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          todayProvider.overrideWithValue(Day(2026, 11, 3)),
          deviceTimeZoneProvider.overrideWithValue('UTC'),
        ],
        child: const PoulplanApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jour').last);
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  test('kept with the event, its copy, its follow-up and the sync', () async {
    final e = await doctor(travel: 25);
    expect((await events.findById(e.id))!.travelMinutes, 25);
    expect((await events.duplicate(e)).travelMinutes, 25);
    final next = await events.createFollowUp(
      e,
      Day(2026, 11, 10),
      display: tz.UTC,
    );
    expect(next.travelMinutes, 25);

    // A device on an older version sends events without the field.
    final codec = codecFor('event');
    final fields = (await codec.read(db, e.id))!;
    expect(fields['travelMinutes'], 25);
    await codec.write(db, 'old', {...fields}..remove('travelMinutes'));
    expect((await events.findById('old'))!.travelMinutes, 0);
  });

  test('the widgets receive it, except for all-day events', () async {
    final e = await doctor(travel: 25);
    Map<String, dynamic> entry(CalendarEvent event) => buildWidgetSnapshot(
      [event],
      now: DateTime.utc(2026, 11, 3, 8),
      toLocal: (utc) => utc,
      colorOf: (_) => 0xFF000000,
      firstDayOfWeek: 1,
    ).toJson()['agenda']['2026-11-03'][0];
    expect(entry(e)['travel'], 25);
    expect(entry(e.copyWith(travelMinutes: 0)).containsKey('travel'), isFalse);
    final day = e.copyWith(
      allDay: true,
      start: DateTime.utc(2026, 11, 3),
      end: DateTime.utc(2026, 11, 4),
    );
    expect(entry(day).containsKey('travel'), isFalse);
  });

  testWidgets('paler blocks right before and after the event', (tester) async {
    await tester.runAsync(() => doctor(travel: 30));
    await pumpDay(tester);
    final trips = find.text('Trajet · 30 min');
    expect(trips, findsNWidgets(2));
    Rect block(Finder text) => tester.getRect(
      find.ancestor(of: text, matching: find.byType(Positioned)).first,
    );
    final event = block(find.text('Médecin'));
    final before = block(trips.first);
    final after = block(trips.last);
    expect(before.bottom, closeTo(event.top, 1));
    expect(after.top, closeTo(event.bottom, 1));
    expect(before.height, closeTo(event.height / 2, 1));
    expect(before.width, closeTo(event.width, 1));

    // One box: no gap and the same bar from end to end.
    Finder box(Finder text) => find
        .ancestor(
          of: text,
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is BoxDecoration,
          ),
        )
        .first;
    Rect painted(Finder text) => tester.getRect(
      find.descendant(of: box(text), matching: find.byType(DecoratedBox)).first,
    );
    final title = find.text('Médecin');
    expect(painted(trips.first).bottom, painted(title).top);
    expect(painted(trips.last).top, painted(title).bottom);
    Border bar(Finder text) =>
        ((tester.widget<Container>(box(text)).decoration! as BoxDecoration)
                .border!
            as Border);
    expect(bar(trips.first).left, bar(title).left);
    await unmount(tester);
  });

  testWidgets('ticked and typed in the editor', (tester) async {
    await tester.runAsync(doctor);
    await pumpDay(tester);
    expect(find.textContaining('Trajet ·'), findsNothing);

    Future<void> openEditor() async {
      await tester.tap(find.text('Médecin'));
      // A single tap opens after the double-tap delay.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        find.text('Temps de trajet'),
        find.byType(PoulList).last,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
    }

    final field = find.widgetWithText(
      TextField,
      'Minutes de trajet (aller, puis retour)',
    );
    await openEditor();
    expect(field, findsNothing);
    await tester.tap(find.text('Temps de trajet'));
    await tester.pumpAndSettle();
    await tester.enterText(field, '45');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Trajet · 45 min'), findsNWidgets(2));

    // Unticked: no travel time any more.
    await openEditor();
    await tester.tap(find.text('Temps de trajet'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Trajet ·'), findsNothing);
    await unmount(tester);
  });
}
