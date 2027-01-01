import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:poul_commun/testing.dart';
import 'package:poulplan/app.dart';
import 'package:poulplan/core/time/device_time_zone.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/features/calendar/providers/calendar_providers.dart';
import 'package:timezone/data/latest.dart' as tzdata;

/// Pictures of the screens, to look at them:
/// `CAPTURES=build/captures flutter test test/features/captures_test.dart`,
/// and `CAPTURES_SIZE=1280x720` for a wide window (`docs/screenshots`).
void main() {
  final asked = Platform.environment['CAPTURES'] != null;
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await loadPoulFonts();
    final roboto = FontLoader('Roboto');
    for (final weight in ['Regular', 'Medium', 'Bold']) {
      final file = File(
        '${Platform.environment['HOME']}/flutter/bin/cache/artifacts/'
        'material_fonts/Roboto-$weight.ttf',
      );
      if (file.existsSync()) {
        roboto.addFont(
          Future.value(ByteData.sublistView(file.readAsBytesSync())),
        );
      }
    }
    await roboto.load();
  });

  for (final dark in [false, true]) {
    testWidgets('captures ${dark ? 'dark' : 'light'}', skip: !asked, (
      tester,
    ) async {
      final db = AppDatabase(NativeDatabase.memory());
      final wide = Platform.environment['CAPTURES_SIZE']?.split('x');
      if (wide == null) {
        usePhone(tester);
      } else {
        usePhone(
          tester,
          size: Size(double.parse(wide[0]), double.parse(wide[1])),
        );
      }
      tester.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final today = Day(2026, 12, 29);
      await tester.runAsync(() async {
        final events = EventRepository(db);
        for (final (title, category, day) in [
          ('Galette', 'default-family', 6),
          ('Médecin', 'default-health', 12),
          ('Réunion', 'default-work', 14),
          ('Cinéma', 'default-personal', 16),
          ('Budget', 'default-work', 19),
          ('Piscine', 'default-personal', 20),
          ('Anniversaire', 'default-family', 23),
          ('Point projet', 'default-work', 28),
        ]) {
          await events.create(
            title: title,
            categoryId: category,
            start: DateTime.utc(2027, 1, day, 9),
            end: DateTime.utc(2027, 1, day + (day == 14 ? 3 : 0), 10),
            timeZone: 'UTC',
          );
        }
        DateTime at(int day, int hour, [int minute = 0]) =>
            DateTime.utc(2026, 12, day, hour, minute);
        for (final (title, category, from, to, place) in [
          ('Réunion', 'default-work', at(29, 9), at(29, 10, 30), 'Bureau'),
          ('Point projet', 'default-work', at(29, 10), at(29, 11), null),
          ('Dentiste', 'default-health', at(29, 14), at(29, 15), 'Lyon'),
          ('Courses', 'default-family', at(30, 17), at(30, 18), null),
          ('Concert', 'default-personal', at(31, 20), at(31, 23), 'Halle'),
          ('Piscine', 'default-personal', at(22, 18), at(22, 19), null),
        ]) {
          await events.create(
            title: title,
            categoryId: category,
            location: place,
            start: from,
            end: to,
            timeZone: 'UTC',
          );
        }
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            todayProvider.overrideWithValue(today),
            deviceTimeZoneProvider.overrideWithValue('UTC'),
            familyLinksProvider.overrideWithValue([
              // A task repeated every day, and one without an hour.
              for (final (title, day, hour) in [
                ('Méditer', 21, 7),
                ('Méditer', 27, 7),
                ('Méditer', 28, 7),
                ('Payer le loyer', 28, 0),
                ('Changer le filtre', 29, 0),
                ('Relancer l’assurance', 9, 0),
              ])
                FamilyLink(
                  app: PoulApp.points,
                  id: title,
                  title: title,
                  at: DateTime(2026, 12, day, hour),
                  hasTime: hour > 0,
                  done: true,
                ),
              for (final (app, title, at, hasTime, done) in [
                (PoulApp.points, 'Arroser les plantes', 16, true, false),
                (PoulApp.points, 'Sortir les poubelles', 8, true, true),
                (PoulApp.points, 'Appeler le garage', 0, false, false),
                (PoulApp.pitance, 'Curry de pois chiches', 12, true, false),
                (PoulApp.pitance, 'Soupe de courge', 19, true, false),
              ])
                FamilyLink(
                  app: app,
                  id: title,
                  title: title,
                  at: DateTime(2026, 12, 29, at),
                  hasTime: hasTime,
                  minutes: app == PoulApp.pitance ? 60 : 0,
                  done: done,
                ),
            ]),
          ],
          child: const PoulplanApp(),
        ),
      );
      await tester.pumpAndSettle();
      final folder = dark ? 'dark' : 'light';
      for (final view in ['Mois', 'Jour', 'Semaine', 'Année', 'Agenda']) {
        await tester.tap(find.text(view).last);
        await tester.pumpAndSettle();
        await capture(tester, '$folder/$view');
        if (view == 'Mois') {
          for (final way in ['Suivant', 'Précédent']) {
            await tester.tap(find.byTooltip(way));
            await tester.pump();
            for (var i = 1; i <= 6; i++) {
              await tester.pump(const Duration(milliseconds: 90));
              await capture(tester, '$folder/$view-$way-$i');
            }
            await tester.pumpAndSettle();
          }
        }
        if (view != 'Jour' && view != 'Semaine') continue;
        final finger = await tester.startGesture(const Offset(200, 600));
        for (var i = 1; i <= 24; i++) {
          await finger.moveBy(const Offset(0, -12));
          await tester.pump(const Duration(milliseconds: 16));
          if (i % 8 == 0) await capture(tester, '$folder/$view-envol-$i');
        }
        await finger.up();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Nouvel événement'));
      await tester.pumpAndSettle();
      await capture(tester, '$folder/Nouveau');
      await tester.tapAt(const Offset(200, 40));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Paramètres'));
      await tester.pumpAndSettle();
      await capture(tester, '$folder/Reglages');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    });
  }
}
