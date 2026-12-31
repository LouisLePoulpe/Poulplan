import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show InsertMode, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/providers.dart';
import 'package:poulplan/data/sync/change_recorder.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/domain/entities/event_category.dart';
import 'package:poulplan/features/sync/providers/sync_controller.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../poulapp/poul_synchro/test/fake_eurobase.dart';

/// PoulPlan on one device: database, account and sync controller, as started
/// by main().
class Device {
  Device._(this.db, this.account, this.box);

  static Future<Device> start(
    FakeEurobase server, {
    AppDatabase? db,
    MemoryAccountStore? store,
  }) async {
    db ??= AppDatabase(NativeDatabase.memory());
    final account = PoulAccount(
      Eurobase(server.url, FakeEurobase.key),
      store ??= MemoryAccountStore(),
      derive: (email, password) async =>
          AccountKey.fromPassword(email, password, iterations: 2),
    )..open();
    account.start();
    final box = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountProvider.overrideWithValue(account),
        hlcClockProvider.overrideWithValue(await loadHlcClock(db)),
      ],
    );
    final device = Device._(db, account, box).._store = store;
    box.listen(syncControllerProvider, (_, _) {});
    return device;
  }

  final AppDatabase db;
  final PoulAccount account;
  final ProviderContainer box;
  late final MemoryAccountStore _store;

  SyncController get sync => box.read(syncControllerProvider.notifier);
  SyncStatus get status => box.read(syncControllerProvider);

  Future<List<CalendarEvent>> events() => box
      .read(eventRepositoryProvider)
      .watchBetween(Day(2026, 1, 1), Day(2026, 12, 31))
      .first;
  Future<Set<String>> titles() async => {
    for (final e in await events()) e.title,
  };

  Future<CalendarEvent> add(String title, {int day = 3}) => box
      .read(eventRepositoryProvider)
      .create(
        title: title,
        start: DateTime.utc(2026, 11, day, 9),
        end: DateTime.utc(2026, 11, day, 10),
        timeZone: 'UTC',
      );
  Future<void> change(String title, CalendarEvent Function(CalendarEvent) by) =>
      events().then(
        (all) => box
            .read(eventRepositoryProvider)
            .update(by(all.singleWhere((e) => e.title == title))),
      );

  /// The app is closed, then opened again.
  Future<Device> restart(FakeEurobase server) async {
    await stop();
    return start(server, db: db, store: _store);
  }

  Future<void> stop() async {
    await account.stop();
    box.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeEurobase server;
  late Device a, b;

  Future<void> until(FutureOr<bool> Function() test) async {
    for (var i = 0; i < 300; i++) {
      if (await test()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('Never came');
  }

  setUpAll(() {
    HttpOverrides.global = null;
    tzdata.initializeTimeZones();
  });
  setUp(() async {
    server = await FakeEurobase.start();
    a = await Device.start(server);
    b = await Device.start(server);
  });
  tearDown(() async {
    await a.stop();
    await b.stop();
    await a.db.close();
    await b.db.close();
    await server.stop();
  });

  Future<void> signIn() async {
    await a.account.create(
      email: 'louis@example.com',
      password: 'secret',
      name: 'Louis',
    );
    await until(() => a.status.lastSync != null);
    await b.account.signIn('louis@example.com', 'secret');
    await until(() => b.status.lastSync != null);
  }

  test('an event written here arrives there, and the way back', () async {
    await a.add('Dentiste');
    await signIn();
    await until(() async => (await b.titles()).contains('Dentiste'));
    await b.change('Dentiste', (e) => e.copyWith(title: 'Orthodontiste'));
    await b.sync.syncNow();
    await until(() async => (await a.titles()).contains('Orthodontiste'));
    expect(await a.titles(), {'Orthodontiste'});
    final event = (await a.events()).single;
    await a.box.read(eventRepositoryProvider).delete(event.id);
    await a.sync.syncNow();
    await until(() async => (await b.titles()).isEmpty);
    expect(await a.db.select(a.db.syncConflicts).get(), isEmpty);
    expect(await b.db.select(b.db.syncConflicts).get(), isEmpty);
  });

  test('nothing readable on the server', () async {
    await a.add('Rendez-vous secret');
    await signIn();
    final kept = server.tables.toString();
    expect(kept, isNot(contains('secret')));
    expect(kept, isNot(contains('Rendez')));
    expect(server.tables['poul_fichiers'], isNotEmpty);
  });

  test('server away, then app restarted: everything catches up', () async {
    await signIn();
    server.down = true;
    await a.add('Piscine');
    await b.add('Concert', day: 4);
    await a.sync.syncNow();
    expect(a.status.phase, SyncPhase.offline);
    expect(await a.titles(), {'Piscine'});
    a = await a.restart(server);
    server.down = false;
    await until(() => a.status.signedIn);
    for (final device in [a, b]) {
      await until(() async {
        await a.sync.syncNow();
        await b.sync.syncNow();
        return (await device.titles()).length == 2;
      });
      expect(await device.titles(), {'Piscine', 'Concert'});
    }
  });

  test('the same field changed on both sides is shown to the user', () async {
    await a.add('Repas');
    await signIn();
    await until(() async => (await b.titles()).contains('Repas'));
    await a.account.stop();
    await b.account.stop();
    await a.change('Repas', (e) => e.copyWith(title: 'Repas chez Marie'));
    await b.change('Repas', (e) => e.copyWith(title: 'Repas chez Paul'));
    await a.sync.syncNow();
    await b.sync.syncNow();
    expect(await b.db.select(b.db.syncConflicts).get(), hasLength(1));
    await a.sync.syncNow();
    expect(await a.titles(), await b.titles());
  });

  test('restarted without news: nothing is read again nor sent', () async {
    await a.add('Repas');
    await signIn();
    // What each of them still had to send does not count.
    await until(
      () => [a, b].every((device) => !device.account.personal.hasUnsent),
    );
    final files = server.tables['poul_fichiers']!.length;
    a = await a.restart(server);
    await until(() => a.status.lastSync != null);
    final report = await a.db.select(a.db.syncMeta).get();
    expect(report.where((m) => m.dirty), isEmpty);
    await a.sync.syncNow();
    expect(server.tables['poul_fichiers'], hasLength(files));
  });

  test('two devices alike through the previous server: nothing twice, '
      'nothing lost', () async {
    for (final (i, title) in [
      'Dentiste',
      'Piscine',
      'Repas',
      'Annulé',
    ].indexed) {
      await a.add(title, day: i + 2);
    }
    // What the previous server left on both: same records, same versions,
    // everything sent, and a cursor that means nothing here.
    final events = await a.db.select(a.db.events).get();
    final metas = await a.db.select(a.db.syncMeta).get();
    for (final db in [a.db, b.db]) {
      await db.batch((batch) {
        batch.insertAll(db.events, events, mode: InsertMode.insertOrReplace);
        batch.insertAll(db.syncMeta, [
          for (final m in metas)
            m.copyWith(
              dirty: false,
              serverRev: const Value(41),
              baseVersions: Value(m.versions),
            ),
        ], mode: InsertMode.insertOrReplace);
        batch.insert(
          db.settings,
          SettingsCompanion.insert(key: 'sync_cursor', value: '480'),
          mode: InsertMode.insertOrReplace,
        );
      });
    }
    // Then each of them changes something before joining the account.
    await b.change('Piscine', (e) => e.copyWith(title: 'Piscine couverte'));
    await b.add('Concert', day: 6);
    await a.add('Cinéma', day: 7);
    final cancelled = (await a.events()).singleWhere(
      (e) => e.title == 'Annulé',
    );
    await a.box.read(eventRepositoryProvider).delete(cancelled.id);
    await signIn();
    for (var i = 0; i < 3; i++) {
      await a.sync.syncNow();
      await b.sync.syncNow();
    }
    const all = {'Dentiste', 'Piscine couverte', 'Repas', 'Concert', 'Cinéma'};
    for (final device in [a, b]) {
      expect(await device.titles(), all);
      expect(await device.events(), hasLength(all.length));
      expect(await device.db.select(device.db.syncConflicts).get(), isEmpty);
    }
  });

  test('another account: everything of this device goes to it', () async {
    await a.add('Repas');
    await signIn();
    await a.account.signOut();
    await until(() => !a.status.signedIn);
    expect(await a.titles(), {'Repas'});
    await a.account.create(
      email: 'autre@example.com',
      password: 'secret',
      name: 'Autre',
    );
    await until(() => a.status.lastSync != null);
    await b.account.signOut();
    await until(() => !b.status.signedIn);
    await b.box
        .read(eventRepositoryProvider)
        .delete((await b.events()).single.id);
    final c = await Device.start(server);
    addTearDown(() async {
      await c.stop();
      await c.db.close();
    });
    await c.account.signIn('autre@example.com', 'secret');
    await until(() async => (await c.titles()).contains('Repas'));
  });

  group('categories', () {
    Future<Map<String, int>> of(Device d) async => {
      for (final c
          in await d.box.read(categoryRepositoryProvider).watchAll().first)
        c.name: c.color,
    };
    Future<void> alter(Device d, String name, {String? to, int? color}) async {
      final repository = d.box.read(categoryRepositoryProvider);
      final c = (await repository.watchAll().first).singleWhere(
        (c) => c.name == name,
      );
      await repository.update(
        EventCategory(
          id: c.id,
          name: to ?? c.name,
          color: color ?? c.color,
          sortOrder: c.sortOrder,
        ),
      );
    }

    Future<void> noQuestion() async {
      for (final d in [a, b]) {
        expect(await d.db.select(d.db.syncConflicts).get(), isEmpty);
      }
    }

    test('a new name or colour reaches the other device', () async {
      await signIn();
      await alter(a, 'Travail', to: 'Boulot', color: 1);
      await a.sync.syncNow();
      await until(() async => (await of(b))['Boulot'] == 1);
      expect(await of(b), hasLength(4));
      await noQuestion();
    });

    test('changed before 1.8.0, when it was not sent: it goes too', () async {
      await signIn();
      await (a.db.update(a.db.categories)
            ..where((c) => c.id.equals('default-work')))
          .write(const CategoriesCompanion(color: Value(7)));
      await a.sync.syncNow();
      await until(() async => (await of(b))['Travail'] == 7);
      await noQuestion();
    });

    test('a new device takes the list as it is', () async {
      await a.account.create(
        email: 'louis@example.com',
        password: 'secret',
        name: 'Louis',
      );
      await until(() => a.status.lastSync != null);
      await alter(a, 'Travail', to: 'Boulot', color: 1);
      await a.box.read(categoryRepositoryProvider).delete('default-health');
      await a.sync.syncNow();
      await until(() => !a.account.own('plan').hasUnsent);
      await b.account.signIn('louis@example.com', 'secret');
      await until(() => b.status.lastSync != null);
      expect((await of(b)).keys, ['Personnel', 'Boulot', 'Famille']);
      expect(await of(b), await of(a));
      await noQuestion();
    });

    group('shared with PoulPoints', () {
      late PoulAccount points;
      Map<String, int> list = {};

      /// As PoulPoints does, with [here] as its list.
      Future<void> exchange(Map<String, int> here) async {
        await points.exchangeOwn('points');
        await points.exchangePersonal();
        final step = points.compareCategories(PoulApp.points, [
          for (final c in here.entries)
            OwnCategory(c.key, name: c.key, color: c.value),
        ], byName: true);
        list = {...here};
        for (final c in step.changes) {
          list.remove(c.ref);
        }
        for (final c in step.changes) {
          if (!c.removed) list[c.name] = c.color;
        }
        step.commit();
        await points.exchangePersonal();
        await points.exchangeOwn('points');
      }

      setUp(() async {
        await signIn();
        points = PoulAccount(
          Eurobase(server.url, FakeEurobase.key),
          MemoryAccountStore(),
          derive: (email, password) async =>
              AccountKey.fromPassword(email, password, iterations: 2),
        )..open();
        await points.signIn('louis@example.com', 'secret');
        await exchange({'Travail': 5, 'Jardin': 6});
      });
      tearDown(() => points.stop());

      test('one list for both, on every device', () async {
        expect(list.keys.toSet(), {
          'Travail',
          'Jardin',
          'Personnel',
          'Famille',
          'Santé',
        });
        // A colour chosen there, against the one every installation has.
        expect(list['Travail'], 5);
        for (final d in [a, b]) {
          await until(
            () async =>
                (await of(d))['Travail'] == 5 && (await of(d))['Jardin'] == 6,
          );
          expect(await of(d), hasLength(5));
        }
        await noQuestion();
      });

      test('changed there: seen here at once, the events follow', () async {
        final event = await a.box
            .read(eventRepositoryProvider)
            .create(
              title: 'Réunion',
              start: DateTime.utc(2026, 11, 3, 9),
              end: DateTime.utc(2026, 11, 3, 10),
              timeZone: 'UTC',
              categoryId: 'default-work',
            );
        // As the app does for a new name: under the same number.
        await points.exchangePersonal();
        final step = points.compareCategories(
          PoulApp.points,
          [
            for (final c in list.entries)
              if (c.key != 'Travail')
                OwnCategory(c.key, name: c.key, color: c.value),
            const OwnCategory('Boulot', name: 'Boulot', color: 9),
          ],
          byName: true,
          renamed: {
            for (final id in points.personal.all('category').entries)
              if (id.value['name'] == 'Travail') id.key: 'Boulot',
          },
        )..commit();
        expect(step.changes, isEmpty);
        await points.exchangePersonal();
        await until(() async => (await of(a))['Boulot'] == 9);
        await until(() async => (await of(b))['Boulot'] == 9);
        expect((await of(a)).keys, isNot(contains('Travail')));
        expect((await a.events()).single.id, event.id);
        expect((await a.events()).single.categoryId, 'default-work');
        await noQuestion();
      });

      test('changed here: seen there', () async {
        await until(() async => (await of(a)).containsKey('Jardin'));
        await alter(a, 'Jardin', to: 'Potager', color: 3);
        await a.box.read(categoryRepositoryProvider).delete('default-health');
        await a.sync.syncNow();
        await until(() async {
          await exchange(list);
          return list['Potager'] == 3;
        });
        expect(list.keys, isNot(contains('Jardin')));
        expect(list.keys, isNot(contains('Santé')));
      });

      test('removed there: the events stay, without it', () async {
        await until(() async => (await of(a)).containsKey('Jardin'));
        final jardin =
            (await a.box.read(categoryRepositoryProvider).watchAll().first)
                .singleWhere((c) => c.name == 'Jardin');
        await a.add('Semis');
        await a.change('Semis', (e) => e.copyWith(categoryId: () => jardin.id));
        await a.sync.syncNow();
        await exchange({...list}..remove('Jardin'));
        await until(() async => !(await of(a)).containsKey('Jardin'));
        await until(() async => !(await of(b)).containsKey('Jardin'));
        expect(await a.titles(), {'Semis'});
        // Created again there: the event finds its category.
        await exchange({...list, 'Jardin': 8});
        await until(() async => (await of(a))['Jardin'] == 8);
        expect(
          (await a.box.read(categoryRepositoryProvider).watchAll().first)
              .singleWhere((c) => c.name == 'Jardin')
              .id,
          jardin.id,
        );
        await noQuestion();
      });
    });
  });
}
