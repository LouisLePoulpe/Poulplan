import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:poulplan/app.dart';
import 'package:poulplan/core/time/device_time_zone.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/features/calendar/providers/calendar_providers.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// A single tap on an event opens it once the double-tap delay is over.
const doubleTapWait = Duration(milliseconds: 400);

// « Revenir… » : double-tap sur un rendez-vous → calendrier du mois → jour →
// la suite est créée, liée au premier, visible dans l'onglet « Historique ».
void main() {
  late AppDatabase db;
  late EventRepository events;

  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('fr');
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    events = EventRepository(db, display: () => tz.UTC);
  });

  tearDown(() => db.close());

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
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
    return ProviderScope.containerOf(
      tester.element(find.byType(PoulplanApp)),
    );
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<CalendarEvent> insertGarage(WidgetTester tester) async {
    final event = await tester.runAsync(
      () => events.create(
        title: 'Garage',
        location: 'Rue des Lilas',
        start: DateTime.utc(2026, 11, 5, 14),
        end: DateTime.utc(2026, 11, 5, 15),
        timeZone: 'UTC',
      ),
    );
    await tester.pumpAndSettle();
    return event!;
  }

  Future<List<CalendarEvent>> allEvents(WidgetTester tester) async =>
      (await tester.runAsync(
        () => events.watchBetween(Day(2026, 1, 1), Day(2027, 12, 31)).first,
      ))!;

  testWidgets('double tap → pick a day → the follow-up is created there', (
    tester,
  ) async {
    final container = await pumpApp(tester);
    final first = await insertGarage(tester);

    // Double tap on the event of the month view.
    await tester.tap(find.text('Garage'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Garage'));
    await tester.pumpAndSettle();

    // A month calendar opens: pick the 18th.
    final picker = find.byType(DatePickerDialog);
    expect(picker, findsOneWidget);
    expect(find.text('Suite de « Garage »'), findsOneWidget);
    await tester.tap(find.descendant(of: picker, matching: find.text('18')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Créer la suite'));
    await tester.pumpAndSettle();

    final all = await allEvents(tester);
    expect(all, hasLength(2));
    final next = all.firstWhere((e) => e.id != first.id);
    expect(next.title, 'Garage (2)');
    expect(next.start, DateTime.utc(2026, 11, 18, 14));
    expect(next.end, DateTime.utc(2026, 11, 18, 15));
    expect(next.threadId, first.id);
    expect(next.location, 'Rue des Lilas');
    // The first visit has not moved.
    expect(
      all.firstWhere((e) => e.id == first.id).start,
      DateTime.utc(2026, 11, 5, 14),
    );

    // No editor: back to the calendar, on that day, in a time grid where
    // the new event can be dragged to another hour.
    expect(find.text("Modifier l'événement"), findsNothing);
    expect(container.read(focusedDayProvider), Day(2026, 11, 18));
    expect(container.read(calendarViewProvider), CalendarViewType.day);
    expect(find.text('Garage (2)'), findsWidgets);
    expect(
      find.text("« Garage (2) » créé : fais-le glisser pour changer l'heure"),
      findsOneWidget,
    );

    // Undo removes the follow-up only.
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect((await allEvents(tester)).map((e) => e.id), [first.id]);
    await unmount(tester);
  });

  testWidgets('cancelling the calendar creates nothing', (tester) async {
    await pumpApp(tester);
    await insertGarage(tester);
    await tester.tap(find.text('Garage'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Garage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annuler').last);
    await tester.pumpAndSettle();
    expect(await allEvents(tester), hasLength(1));
    await unmount(tester);
  });

  testWidgets('« Revenir… » in the editor menu', (tester) async {
    final container = await pumpApp(tester);
    final first = await insertGarage(tester);
    await tester.tap(find.text('Garage'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revenir…'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text('20'),
      ),
    );
    await tester.tap(find.text('Créer la suite'));
    await tester.pumpAndSettle();
    final next = (await allEvents(tester)).firstWhere((e) => e.id != first.id);
    expect(next.start, DateTime.utc(2026, 11, 20, 14));
    expect(next.threadId, first.id);
    // The editor closed, the calendar shows that day.
    expect(find.text("Modifier l'événement"), findsNothing);
    expect(container.read(focusedDayProvider), Day(2026, 11, 20));
    await unmount(tester);
  });

  testWidgets('the « Historique » tab lists and opens the linked events', (
    tester,
  ) async {
    await pumpApp(tester);
    final first = await insertGarage(tester);
    await tester.runAsync(
      () => events.createFollowUp(first, Day(2026, 11, 18), display: tz.UTC),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Garage'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    expect(find.text("Modifier l'événement"), findsOneWidget);
    expect(find.text('Détails'), findsOneWidget);

    await tester.tap(find.text('Historique (1)'));
    await tester.pumpAndSettle();
    // Only the other events of the chain, the 18th being in the past.
    expect(find.text('Passés'), findsOneWidget);
    expect(find.text('Garage (2)'), findsOneWidget);
    expect(find.text('Mercredi 18 novembre 2026 · 14:00 – 15:00\nRue des Lilas'),
        findsOneWidget);

    // Tapping it opens it; its own history lists the first visit.
    await tester.tap(find.text('Garage (2)'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Garage (2)'), findsOneWidget);
    await tester.tap(find.text('Historique (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Garage'), findsOneWidget);

    // Back to the details: the form kept its state.
    await tester.tap(find.text('Détails'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Garage (2)'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a lone event shows an empty history', (tester) async {
    await pumpApp(tester);
    await insertGarage(tester);
    await tester.tap(find.text('Garage'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historique'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Aucun autre événement lié'), findsOneWidget);
    await unmount(tester);
  });
}
