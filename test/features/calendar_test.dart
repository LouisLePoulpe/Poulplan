import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:poulplan/app.dart';
import 'package:poulplan/core/time/device_time_zone.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/features/calendar/presentation/views/month_view.dart';
import 'package:poulplan/features/calendar/presentation/widgets/side_flight.dart';
import 'package:poulplan/features/calendar/providers/calendar_providers.dart';
import 'package:timezone/data/latest.dart' as tzdata;

/// A single tap on an event opens it once the double-tap delay is over
/// (a double tap creates its follow-up).
const doubleTapWait = Duration(milliseconds: 400);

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

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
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
  }

  // Drift stream queries and the time grid clock use timers: tear the tree
  // down before the test ends.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<CalendarEvent> insert(
    WidgetTester tester,
    String title,
    DateTime start,
    DateTime end, {
    bool allDay = false,
  }) async {
    final event = await tester.runAsync(
      () => events.create(
        title: title,
        allDay: allDay,
        start: start,
        end: end,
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

  Future<void> selectView(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('month view in French, navigation and today', (tester) async {
    await pumpApp(tester);
    expect(find.text('Novembre 2026'), findsOneWidget);
    expect(find.text('lun.'), findsOneWidget);
    await tester.tap(find.byTooltip('Suivant'));
    await tester.pumpAndSettle();
    expect(find.text('Décembre 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Précédent'));
    await tester.tap(find.byTooltip('Précédent'));
    await tester.pumpAndSettle();
    expect(find.text('Octobre 2026'), findsOneWidget);
    await tester.tap(find.byTooltip("Aujourd'hui"));
    await tester.pumpAndSettle();
    expect(find.text('Novembre 2026'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('an event inserted in the database appears in all five views', (
    tester,
  ) async {
    await pumpApp(tester);
    await insert(
      tester,
      'Réunion',
      DateTime.utc(2026, 11, 3, 9),
      DateTime.utc(2026, 11, 3, 10),
    );
    expect(find.text('Réunion'), findsOneWidget);

    await selectView(tester, 'Jour');
    expect(find.text('Mardi 3 novembre'), findsOneWidget);
    expect(find.text('Réunion'), findsOneWidget);
    expect(find.text('09:00 – 10:00'), findsOneWidget);

    await selectView(tester, 'Semaine');
    expect(find.text('2 – 8 nov. 2026'), findsOneWidget);
    expect(find.text('Réunion'), findsOneWidget);

    await selectView(tester, 'Agenda');
    expect(find.text('Réunion'), findsOneWidget);
    expect(find.text('Mardi 3 novembre 2026'), findsOneWidget);

    await selectView(tester, 'Année');
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('Novembre'), findsOneWidget);
    // Tapping a day of the year view opens the day view.
    await tester.tap(find.text('Décembre'));
    await tester.pumpAndSettle();
    expect(find.text('Décembre 2026'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('quick creation from the + button', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Nouvel événement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Piscine');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Piscine'), findsOneWidget);
    final saved = await allEvents(tester);
    expect(saved.single.title, 'Piscine');
    expect(Day.fromDateTime(saved.single.start), Day(2026, 11, 3));
    await unmount(tester);
  });

  testWidgets('quick creation refuses an empty title', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Nouvel événement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Le titre est obligatoire'), findsOneWidget);
    expect(await allEvents(tester), isEmpty);
    await unmount(tester);
  });

  testWidgets('edit, delete, undo and duplicate through the editor', (
    tester,
  ) async {
    await pumpApp(tester);
    await insert(
      tester,
      'Dentiste',
      DateTime.utc(2026, 11, 5, 14),
      DateTime.utc(2026, 11, 5, 15),
    );

    // Edit.
    await tester.tap(find.text('Dentiste'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    expect(find.text("Modifier l'événement"), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Dentiste'),
      'Orthodontiste',
    );
    // Lower in the form (below the « Détails / Historique » tabs).
    final location = find.widgetWithText(TextField, 'Lieu');
    await tester.dragUntilVisible(
      location,
      find.byType(PoulList).last,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.enterText(location, 'Lyon');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Orthodontiste'), findsOneWidget);
    expect((await allEvents(tester)).single.location, 'Lyon');

    // Duplicate.
    await tester.tap(find.text('Orthodontiste'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dupliquer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Annuler'));
    await tester.pumpAndSettle();
    expect(find.text('Orthodontiste'), findsNWidgets(2));

    // Delete then undo.
    await tester.tap(find.text('Orthodontiste').first);
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Orthodontiste'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.text('Orthodontiste'), findsNWidgets(2));

    // Delete again: the « undo » bar goes away by itself.
    await tester.tap(find.text('Orthodontiste').first);
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsNothing);
    await unmount(tester);
  });

  testWidgets('events can be left out of the month view', (tester) async {
    await pumpApp(tester);
    await tester.runAsync(
      () => events.create(
        title: 'Dodo',
        start: DateTime.utc(2026, 11, 3, 22),
        end: DateTime.utc(2026, 11, 4, 6),
        timeZone: 'UTC',
        rrule: 'FREQ=DAILY',
        showInMonth: false,
      ),
    );
    await insert(
      tester,
      'Dentiste',
      DateTime.utc(2026, 11, 4, 9),
      DateTime.utc(2026, 11, 4, 10),
    );
    expect(find.text('Dentiste'), findsOneWidget);
    expect(find.text('Dodo'), findsNothing);
    await selectView(tester, 'Semaine');
    expect(find.text('Dodo'), findsWidgets);
    await unmount(tester);
  });

  testWidgets('the editor sets « shown in the month view »', (tester) async {
    await pumpApp(tester);
    await insert(
      tester,
      'Sieste',
      DateTime.utc(2026, 11, 4, 13),
      DateTime.utc(2026, 11, 4, 14),
    );
    await tester.tap(find.text('Sieste'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    final option = find.text('Afficher dans la vue Mois');
    await tester.dragUntilVisible(
      option,
      find.byType(PoulList).last,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Sieste'), findsNothing);
    expect((await allEvents(tester)).single.showInMonth, isFalse);
    await unmount(tester);
  });

  testWidgets('full editor creates a multi-day all-day event', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Nouvel événement'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Vacances');
    await tester.tap(find.text("Plus d'options"));
    await tester.pumpAndSettle();
    expect(find.text('Nouvel événement'), findsOneWidget);
    await tester.tap(find.text('Toute la journée'));
    await tester.pumpAndSettle();
    // End date: pick the 6th.
    // The end date button (its date depends on the default start hour).
    await tester.tap(
      find
          .descendant(
            of: find.byKey(const ValueKey('end')),
            matching: find.byType(OutlinedButton),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('6'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();

    final saved = (await allEvents(tester)).single;
    expect(saved.allDay, isTrue);
    expect(saved.start, DateTime.utc(2026, 11, 3));
    expect(saved.end, DateTime.utc(2026, 11, 7));
    // One continuous bar over the 4 days.
    expect(find.text('Vacances'), findsOneWidget);
    final bar = tester.getSize(
      find.ancestor(
        of: find.text('Vacances'),
        matching: find.byType(MonthEventChip),
      ),
    );
    expect(bar.width, greaterThan(3.5 * (1200 - 80) / 7));
    await unmount(tester);
  });

  testWidgets('editor rejects an end before the start', (tester) async {
    await pumpApp(tester);
    await insert(
      tester,
      'Cours',
      DateTime.utc(2026, 11, 5, 14),
      DateTime.utc(2026, 11, 5, 15),
    );
    await tester.tap(find.text('Cours'));
    await tester.pump(doubleTapWait);
    await tester.pumpAndSettle();
    // Move the end date one day earlier than the start.
    await tester.tap(find.text('jeu. 5 nov. 2026').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('La fin doit être après le début'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('drag and drop to another day in the month view', (tester) async {
    await pumpApp(tester);
    await insert(
      tester,
      'Réunion',
      DateTime.utc(2026, 11, 3, 9),
      DateTime.utc(2026, 11, 3, 10),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Réunion')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(find.text('20')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final moved = (await allEvents(tester)).single;
    expect(moved.start, DateTime.utc(2026, 11, 20, 9));
    expect(moved.end, DateTime.utc(2026, 11, 20, 10));
    await unmount(tester);
  });

  testWidgets('drag and drop to another time in the day view', (tester) async {
    await pumpApp(tester);
    await insert(
      tester,
      'Réunion',
      DateTime.utc(2026, 11, 3, 9),
      DateTime.utc(2026, 11, 3, 10),
    );
    await selectView(tester, 'Jour');
    final start = tester.getCenter(find.text('Réunion'));
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    // 5 hours lower on a 52 px/h grid.
    await gesture.moveTo(start + const Offset(0, 5 * 52));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final moved = (await allEvents(tester)).single;
    expect(moved.start, DateTime.utc(2026, 11, 3, 14));
    expect(moved.end, DateTime.utc(2026, 11, 3, 15));
    await unmount(tester);
  });

  /// What is turned at this moment: in the air.
  Iterable<TransformLayer> flying(WidgetTester tester) => tester.layers
      .whereType<TransformLayer>()
      .where((layer) => layer.transform!.storage[1].abs() > .02);

  for (final view in ['Jour', 'Semaine']) {
    testWidgets('$view: events take off under the header, hours do not', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(1100, 700));
      await selectView(tester, view);
      Future<int> scroll() async {
        final finger = await tester.startGesture(const Offset(600, 600));
        var seen = 0;
        for (var i = 0; i < 24; i++) {
          await finger.moveBy(const Offset(0, -15));
          await tester.pump(const Duration(milliseconds: 16));
          if (flying(tester).isNotEmpty) seen++;
        }
        await finger.up();
        await tester.pumpAndSettle();
        return seen;
      }

      // Nothing but hours: they only scroll.
      expect(find.text('08:00').hitTestable(), findsOneWidget);
      expect(await scroll(), 0);
      expect(find.text('08:00').hitTestable(), findsNothing);
      await tester.dragFrom(const Offset(600, 300), const Offset(0, 330));
      await tester.pumpAndSettle();

      await insert(
        tester,
        'Réunion',
        DateTime.utc(2026, 11, 3, 9),
        DateTime.utc(2026, 11, 3, 10),
      );
      expect(await scroll(), greaterThan(8));
      expect(flying(tester), isEmpty);
      expect(find.text('Réunion').hitTestable(), findsNothing);

      // Back at the top of the day, everything has landed, and opens.
      await tester.dragFrom(const Offset(600, 300), const Offset(0, 330));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Réunion'));
      await tester.pump(doubleTapWait);
      await tester.pumpAndSettle();
      expect(find.byType(PoulScaffold), findsWidgets);
      expect(find.text('Jour'), findsNothing);
      await unmount(tester);
    });
  }

  group('from month to month', () {
    // November and December 2026, two events nowhere else than in theirs.
    Future<void> open(WidgetTester tester) async {
      await pumpApp(tester, size: const Size(1100, 700));
      for (final (title, month) in [('Novembre', 11), ('Décembre', 12)]) {
        await insert(
          tester,
          title,
          DateTime.utc(2026, month, 17, 9),
          DateTime.utc(2026, month, 17, 10),
        );
      }
    }

    Iterable<RenderSideFly> inTheAir(WidgetTester tester) => tester
        .allRenderObjects
        .whereType<RenderSideFly>()
        .where((event) => event.inTheAir);

    /// Where the text is painted, flight included.
    double x(WidgetTester tester, String title) {
      RenderObject? o = tester.renderObject(find.text(title));
      while (o is! RenderSideFly) {
        o = o!.parent;
      }
      return o.seenAt.dx;
    }

    /// Every place of [title], frame after frame, until nothing moves.
    Future<Map<String, List<double>>> watch(WidgetTester tester) async {
      final places = <String, List<double>>{'Novembre': [], 'Décembre': []};
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final MapEntry(key: title, value: list) in places.entries) {
          if (find.text(title).evaluate().isNotEmpty) {
            list.add(x(tester, title));
          }
        }
      }
      await tester.pumpAndSettle();
      return places;
    }

    testWidgets('swiped to the left, events leave to the left and the new '
        'ones land from the right, and back', (tester) async {
      await open(tester);
      final home = x(tester, 'Novembre');
      await tester.fling(
        find.text('Novembre').first,
        const Offset(-300, 0),
        1000,
      );
      var seen = await watch(tester);
      expect(find.text('Décembre 2026'), findsOneWidget);
      expect(find.text('Novembre'), findsNothing);
      expect(seen['Novembre']!.reduce(min), lessThan(home - 300));
      expect(seen['Novembre']!.reduce(max), lessThan(home + 10));
      final there = x(tester, 'Décembre');
      expect(seen['Décembre']!.reduce(max), greaterThan(there + 300));
      expect(seen['Décembre']!.reduce(min), greaterThan(there - 10));

      await tester.tap(find.byTooltip('Précédent'));
      seen = await watch(tester);
      expect(find.text('Décembre'), findsNothing);
      expect(seen['Décembre']!.reduce(max), greaterThan(there + 300));
      expect(seen['Novembre']!.reduce(min), lessThan(home - 300));
      expect(x(tester, 'Novembre'), home);
      expect(inTheAir(tester), isEmpty);
      await unmount(tester);
    });

    testWidgets('the grid does not wait for the events', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Suivant'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Still in the air, but a day can already be opened.
      expect(inTheAir(tester), isNotEmpty);
      await tester.tapAt(tester.getCenter(find.text('9').first));
      await tester.pumpAndSettle();
      expect(find.textContaining('9 décembre'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('turned faster than they fly, and by the keyboard', (
      tester,
    ) async {
      await open(tester);
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump(const Duration(milliseconds: 40));
      }
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      expect(find.text('Novembre 2026'), findsOneWidget);
      expect(find.text('Novembre').hitTestable(), findsOneWidget);
      expect(find.text('Décembre'), findsNothing);

      // From a day chosen with the keyboard, the keys go on working.
      Focus.of(tester.element(find.text('9').first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(find.text('Janvier 2027'), findsOneWidget);

      // An event added to a month without any is simply there.
      await insert(
        tester,
        'Galette',
        DateTime.utc(2027, 1, 20, 9),
        DateTime.utc(2027, 1, 20, 10),
      );
      expect(inTheAir(tester), isEmpty);
      await unmount(tester);
    });

    testWidgets('without animations, they only fade', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await open(tester);
      final home = x(tester, 'Novembre');
      await tester.tap(find.byTooltip('Suivant'));
      final seen = await watch(tester);
      expect(seen['Novembre']!.toSet(), {home});
      expect(seen['Décembre']!.toSet(), {x(tester, 'Décembre')});
      await unmount(tester);
    });
  });

  testWidgets('overlapping events are flagged', (tester) async {
    await pumpApp(tester);
    await insert(
      tester,
      'A',
      DateTime.utc(2026, 11, 3, 9),
      DateTime.utc(2026, 11, 3, 10),
    );
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    await insert(
      tester,
      'B',
      DateTime.utc(2026, 11, 3, 9, 30),
      DateTime.utc(2026, 11, 3, 11),
    );
    expect(find.byIcon(Icons.warning_amber_rounded), findsNWidgets(2));
    await selectView(tester, 'Jour');
    expect(find.byIcon(Icons.warning_amber_rounded), findsNWidgets(2));
    await unmount(tester);
  });

  testWidgets('narrow screens use a bottom navigation bar', (tester) async {
    await pumpApp(tester, size: const Size(412, 900));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    await tester.tap(find.byIcon(Icons.view_agenda_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Afficher plus'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('quick creation on a phone with the keyboard open', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(1080, 2424));
    tester.view.devicePixelRatio = 2.6;
    // On-screen keyboard: about half of the screen.
    tester.view.viewInsets = const FakeViewPadding(bottom: 1100);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Nouvel événement'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text("Plus d'options"));
    await tester.tap(find.text("Plus d'options"));
    await tester.pumpAndSettle();
    expect(find.text('Nouvel événement'), findsOneWidget); // full editor
    await unmount(tester);
  });

  testWidgets('week view on a phone does not overflow', (tester) async {
    await pumpApp(tester, size: const Size(412, 900));
    await insert(
      tester,
      "Réunion d'équipe hebdomadaire",
      DateTime.utc(2026, 11, 3, 9),
      DateTime.utc(2026, 11, 3, 10),
    );
    await insert(
      tester,
      'Appel',
      DateTime.utc(2026, 11, 3, 11),
      DateTime.utc(2026, 11, 3, 11, 15),
    );
    await tester.tap(find.byIcon(Icons.view_week_outlined));
    await tester.pumpAndSettle();
    // A RenderFlex overflow would have thrown during layout.
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('settings: theme, first day of week and categories', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Paramètres'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sombre'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    await tester.tap(find.text('Lundi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dimanche').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Catégories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nouvelle catégorie'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sport');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Sport'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final headers = tester
        .widgetList<Text>(find.textContaining(RegExp(r'^\w+\.$')))
        .map((t) => t.data)
        .toList();
    expect(headers.first, 'dim.');
    await unmount(tester);
  });
}
