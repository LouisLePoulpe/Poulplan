import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:poulplan/app.dart';
import 'package:poulplan/core/format/formatters.dart';
import 'package:poulplan/core/time/device_time_zone.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/links/linked_events.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/calendar/event_days.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/features/calendar/presentation/widgets/event_style.dart';
import 'package:poulplan/features/calendar/providers/calendar_providers.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../poulapp/poul_synchro/test/fake_eurobase.dart';

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('fr');
  });

  final today = Day(2026, 11, 3);
  FamilyLink link(
    String id, {
    PoulApp app = PoulApp.points,
    DateTime? at,
    bool hasTime = true,
    int minutes = 0,
    bool done = false,
  }) => FamilyLink(
    app: app,
    id: id,
    title: 'Titre $id',
    at: at ?? DateTime(2026, 11, 3, 15),
    hasTime: hasTime,
    minutes: minutes,
    done: done,
  );

  test('a task keeps its wall-clock time wherever the phone is', () {
    for (final zone in ['Europe/Paris', 'America/New_York']) {
      final display = tz.getLocation(zone);
      final event = linkedEvents([link('a')], today, today, display).single;
      DateTime local(DateTime utc) => tz.TZDateTime.from(utc, display);
      expect(formatEventTimeOnDay(event, today, local), '15:00', reason: zone);
      expect(event.kind, EventKind.task);
      expect(event.busy, isFalse, reason: 'never said to overlap');
    }
  });

  test('days, meals, end of the day', () {
    final display = tz.getLocation('Europe/Paris');
    DateTime local(DateTime utc) => tz.TZDateTime.from(utc, display);
    final events = linkedEvents(
      [
        link('hier', at: DateTime(2026, 11, 2, 23, 59)),
        link('jour', hasTime: false),
        link('tard', at: DateTime(2026, 11, 3, 23, 50)),
        link(
          'midi',
          app: PoulApp.pitance,
          at: DateTime(2026, 11, 3, 12, 30),
          minutes: 60,
        ),
        link('demain', at: DateTime(2026, 11, 4)),
      ],
      today,
      today,
      display,
    );
    expect(events.map((e) => e.title), [
      'Titre jour',
      'Titre tard',
      'Titre midi',
    ]);
    expect(events[0].allDay, isTrue);
    expect(local(events[1].end), tz.TZDateTime(display, 2026, 11, 4));
    expect(formatEventTimeOnDay(events[2], today, local), 'Repas de midi');
    expect(linkTarget(events[2].id), (app: PoulApp.pitance, item: 'midi'));
    expect(linkTarget('une-id-de-rendez-vous'), isNull);
    expect(linkTarget('link:rien'), isNull);
    expect(
      linkTarget('link:pitance:2026-11-03/lunch')?.item,
      '2026-11-03/lunch',
    );
  });

  test('done on several days: one entry each, all open the same task', () {
    final display = tz.getLocation('Europe/Paris');
    final events = linkedEvents(
      [
        link('a', at: DateTime(2026, 11, 1, 9), done: true),
        link('a', at: DateTime(2026, 11, 2, 9), done: true),
        link('a', at: DateTime(2026, 11, 3, 9)),
      ],
      today.addDays(-6),
      today,
      display,
    );
    expect(events.map((e) => e.done), [true, true, false]);
    expect(events.map((e) => e.id).toSet(), hasLength(3));
    for (final e in events) {
      expect(linkTarget(e.id), (app: PoulApp.points, item: 'a'));
    }
  });

  test('no room for all: what is left to do is shown first', () {
    final events = linkedEvents(
      [link('a', done: true), link('b'), link('c', done: true), link('d')],
      today,
      today,
      tz.getLocation('Europe/Paris'),
    );
    String shown(int room) =>
        shownFirst(events, room).map((e) => e.title.characters.last).join();
    expect(shown(4), 'abcd');
    expect(shown(3), 'bda');
    expect(shown(1), 'b');
    expect(shown(0), '');
  });

  group('with an account', () {
    late AppDatabase db;
    late FakeEurobase server;
    late PoulAccount here, points;

    PoulAccount account() => PoulAccount(
      Eurobase(server.url, FakeEurobase.key),
      MemoryAccountStore(),
      derive: (email, password) async =>
          AccountKey.fromPassword(email, password, iterations: 2),
    )..open();

    setUp(() async {
      HttpOverrides.global = null;
      db = AppDatabase(NativeDatabase.memory());
    });
    tearDown(() => db.close());

    testWidgets('ticked in PoulPoints: done here; deleted there: gone', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final asked = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('fr.poulapp/family'),
        (call) async {
          if (call.method != 'open') return null;
          asked.add(call.arguments);
          return true;
        },
      );
      await tester.runAsync(() async {
        server = await FakeEurobase.start();
        points = account();
        here = account();
        await points.create(
          email: 'lou@example.com',
          password: 'mot de passe',
          name: 'Lou',
        );
        await here.signIn('lou@example.com', 'mot de passe');
      });
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            todayProvider.overrideWithValue(today),
            deviceTimeZoneProvider.overrideWithValue('UTC'),
            accountProvider.overrideWithValue(here),
          ],
          child: const PoulplanApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jour').last);
      await tester.pumpAndSettle();

      Future<void> publish(
        List<FamilyLink> links, [
        List<FamilyLink> past = const [],
      ]) async {
        points.publishLinks(PoulApp.points, links, scope: 'compte', past: past);
        await tester.runAsync(() async {
          await points.sendNow();
          await here.sendNow();
          // The account tells its screens at the end of the event loop.
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
      }

      TextDecoration? decoration() =>
          tester.widget<Text>(find.text('Titre a')).style?.decoration;

      await publish([link('a')]);
      expect(find.text('Titre a'), findsOneWidget);
      expect(find.text('15:00'), findsWidgets);
      expect(find.text('1 tâche'), findsOneWidget);
      expect(find.byType(SourcePoulpe), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('PoulPoints')), findsWidgets);
      expect(decoration(), isNot(TextDecoration.lineThrough));

      await tester.tap(find.text('Titre a'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(asked, [
        {'package': PoulApp.points.packageName, 'item': 'a'},
      ]);

      double opacity() => tester
          .widgetList<Opacity>(
            find.ancestor(
              of: find.text('Titre a'),
              matching: find.byType(Opacity),
            ),
          )
          .fold(1, (all, o) => all * o.opacity);
      expect(opacity(), 1);

      // Still there, at the same place, crossed out and half erased.
      final place = tester.getTopLeft(find.text('Titre a'));
      await publish([link('a', done: true)]);
      expect(decoration(), TextDecoration.lineThrough);
      expect(opacity(), DoneFade.opacity);
      expect(tester.getTopLeft(find.text('Titre a')), place);
      expect(find.text('1 tâche'), findsNothing);

      // A repeated one has moved on to tomorrow: today keeps its trace.
      final tomorrow = DateTime(2026, 11, 4, 15);
      await publish([link('a', at: tomorrow)], [link('a', done: true)]);
      expect(decoration(), TextDecoration.lineThrough);
      expect(opacity(), DoneFade.opacity);
      await tester.tap(find.byTooltip('Suivant'));
      await tester.pumpAndSettle();
      expect(decoration(), isNot(TextDecoration.lineThrough));
      expect(opacity(), 1);
      for (final view in ['Semaine', 'Mois', 'Agenda']) {
        await tester.tap(find.text(view).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: view);
      }
      await tester.tap(find.text('Jour').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Précédent'));
      await tester.pumpAndSettle();
      expect(decoration(), TextDecoration.lineThrough);

      await publish(const []);
      expect(find.text('Titre a'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await points.stop();
        await here.stop();
        await server.stop();
      });
      await tester.pump(const Duration(seconds: 20));
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
