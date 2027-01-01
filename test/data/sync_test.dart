import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poul_commun/poul_commun.dart' show CategoryChange;
import 'package:poulplan/data/db/app_database.dart';
import 'package:poulplan/data/repositories/category_repository.dart';
import 'package:poulplan/data/repositories/event_repository.dart';
import 'package:poulplan/data/sync/change_recorder.dart';
import 'package:poulplan/data/sync/conflict_resolver.dart';
import 'package:poulplan/data/sync/sync_engine.dart';
import 'package:poulplan/data/sync/sync_remote.dart';
import 'package:poulplan/domain/calendar/day.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';
import 'package:poulplan/domain/search/search_query.dart';
import 'package:poulplan/domain/sync/hlc.dart';
import 'package:timezone/data/latest.dart' as tzdata;

/// In-memory server with the semantics of `poulplan_push` (supabase/).
class FakeRemote implements SyncRemote {
  final _records = <(String, String), RemoteRecord>{};
  var _rev = 0;
  var offline = false;
  var pushCalls = 0;

  /// Entities the server refuses (older server schema).
  var refused = <String>{};

  void _check() {
    if (offline) throw Exception('network unreachable');
  }

  @override
  Future<List<RemoteRecord>> pull(int afterRev, {int limit = 500}) async {
    _check();
    return (_records.values.where((r) => r.rev > afterRev).toList()
          ..sort((a, b) => a.rev.compareTo(b.rev)))
        .take(limit)
        .toList();
  }

  @override
  Future<List<PushResult>> push(List<PushItem> items) async {
    _check();
    pushCalls++;
    if (items.any((i) => refused.contains(i.entity))) {
      throw Exception(
        'violates check constraint "poulplan_records_entity_check"',
      );
    }
    return [
      for (final item in items)
        () {
          final key = (item.entity, item.id);
          final current = _records[key];
          if (current != null && current.rev != item.baseRev) {
            return (
              entity: item.entity,
              id: item.id,
              rev: current.rev,
              conflict: true,
            );
          }
          final record = RemoteRecord(
            entity: item.entity,
            id: item.id,
            data: item.data,
            deleted: item.deleted,
            rev: ++_rev,
          );
          _records[key] = record;
          return (
            entity: item.entity,
            id: item.id,
            rev: record.rev,
            conflict: false,
          );
        }(),
    ];
  }

  @override
  Future<RemoteRecord?> fetch(String entity, String id) async {
    _check();
    return _records[(entity, id)];
  }

  /// What another device sent at the same moment, without having seen the
  /// latest: on the PoulApp server, the last one to send covers the other.
  void cover(String entity, String id, Map<String, (Object?, int)> changes) {
    final old = _records[(entity, id)]!;
    _records[(entity, id)] = RemoteRecord(
      entity: entity,
      id: id,
      data: {
        ...old.data,
        'fields': {
          ...old.data['fields'] as Map,
          for (final MapEntry(:key, :value) in changes.entries) key: value.$1,
        },
        'versions': {
          ...old.data['versions'] as Map,
          for (final MapEntry(:key, :value) in changes.entries)
            key: '${Hlc(value.$2, 0, 'c')}',
        },
      },
      deleted: changes['_deleted']?.$1 == true,
      rev: ++_rev,
    );
  }
}

/// One installation of the app: its own database, clock and engine.
class Device {
  Device(this.name, this.remote, {AppDatabase? db})
    : db = db ?? AppDatabase(NativeDatabase.memory()) {
    _connect();
  }

  final String name;
  final FakeRemote remote;
  final AppDatabase db;
  var now = 1000000;
  late ChangeRecorder recorder;
  late EventRepository events;
  late CategoryRepository categories;
  late SyncEngine engine;

  void _connect() {
    recorder = ChangeRecorder(db, HlcClock(name, now: () => now));
    events = EventRepository(
      db,
      recorder: recorder,
      clock: () => DateTime.fromMillisecondsSinceEpoch(now, isUtc: true),
    );
    categories = CategoryRepository(db, recorder: recorder);
    engine = SyncEngine(db, remote, recorder);
  }

  /// Simulates an app restart on the same database.
  void restart() => _connect();

  Future<SyncReport> sync() {
    now += 1000;
    return engine.sync();
  }

  Future<List<CalendarEvent>> all() =>
      events.watchBetween(Day(2026, 1, 1), Day(2026, 12, 31)).first;

  Future<List<SyncConflictRow>> conflicts() =>
      db.select(db.syncConflicts).get();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeRemote remote;
  late Device a;
  late Device b;

  setUpAll(tzdata.initializeTimeZones);

  setUp(() {
    remote = FakeRemote();
    a = Device('deviceA', remote);
    b = Device('deviceB', remote);
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  Future<CalendarEvent> meeting(Device d) => d.events.create(
    title: 'Réunion',
    location: 'Salle A',
    start: DateTime.utc(2026, 3, 10, 9),
    end: DateTime.utc(2026, 3, 10, 10),
    timeZone: 'UTC',
  );

  test(
    'an event created on A appears on B with the same id and fields',
    () async {
      final created = await meeting(a);
      await a.sync();
      final report = await b.sync();
      final onB = (await b.all()).single;
      expect(onB.id, created.id);
      expect(onB.title, 'Réunion');
      expect(onB.location, 'Salle A');
      expect(report.conflicts, 0);
    },
  );

  test('default categories seeded on both devices do not conflict or '
      'duplicate', () async {
    await a.sync();
    await b.sync();
    await a.sync();
    expect(await a.conflicts(), isEmpty);
    expect(await b.conflicts(), isEmpty);
    expect(await b.categories.watchAll().first, hasLength(4));
  });

  group('sub-categories', () {
    Future<Map<String, String?>> tree(Device d) async {
      final all = await d.categories.watchAll().first;
      final names = {for (final c in all) c.id: c.name};
      return {for (final c in all) c.name: names[c.parentId]};
    }

    test('go from one device to the other', () async {
      await a.sync();
      await b.sync();
      await a.categories.create(
        name: 'Jardin',
        color: 1,
        parentId: 'default-family',
      );
      await a.sync();
      await b.sync();
      expect(await tree(b), {
        'Personnel': null,
        'Travail': null,
        'Famille': null,
        'Jardin': 'Famille',
        'Santé': null,
      });
      expect((await tree(b)).keys.toList().indexOf('Jardin'), 3);
      await b.categories.delete('default-family');
      await b.sync();
      await a.sync();
      expect(await tree(a), {
        'Personnel': null,
        'Travail': null,
        'Santé': null,
        'Jardin': null,
      });
      expect(await a.conflicts(), isEmpty);
    });

    test('removed: its events stay in the one it was in', () async {
      final garden = await a.categories.create(
        name: 'Jardin',
        color: 1,
        parentId: 'default-family',
      );
      final event = await a.events.create(
        title: 'Tondre',
        categoryId: garden.id,
        start: DateTime.utc(2026, 3, 10, 9),
        end: DateTime.utc(2026, 3, 10, 10),
        timeZone: 'UTC',
      );
      await a.sync();
      await b.sync();
      await a.categories.delete(garden.id);
      // The same said by another app, on the other device.
      await b.categories.applyShared([CategoryChange.removed(garden.id)]);
      for (final d in [a, b]) {
        expect((await d.all()).single.categoryId, 'default-family');
      }
      await a.sync();
      await b.sync();
      await a.sync();
      expect(await a.conflicts(), isEmpty);
      expect(await b.conflicts(), isEmpty);
      expect((await b.events.findById(event.id))!.categoryId, 'default-family');
      expect(await tree(b), isNot(contains('Jardin')));
    });

    test('a search in a category finds what is in them', () async {
      final garden = await a.categories.create(
        name: 'Jardin',
        color: 1,
        parentId: 'default-family',
      );
      for (final category in [garden.id, 'default-family', 'default-work']) {
        await a.events.create(
          title: category,
          categoryId: category,
          start: DateTime.utc(2026, 3, 10, 9),
          end: DateTime.utc(2026, 3, 10, 10),
          timeZone: 'UTC',
        );
      }
      Future<Set<String>> found(String id) async => {
        for (final e in await a.events.search(SearchQuery(categoryIds: {id})))
          e.title,
      };
      expect(await found('default-family'), {garden.id, 'default-family'});
      expect(await found(garden.id), {garden.id});
    });

    test('nothing is said of them by a device that just got them', () async {
      await a.sync();
      await b.sync();
      await a.categories.create(
        name: 'Jardin',
        color: 1,
        parentId: 'default-family',
      );
      await a.sync();
      await b.sync();
      // B before its update: it kept aside what it does not know, or lost it
      // with a change of its own.
      for (final row in await b.db.select(b.db.syncMeta).get()) {
        if (row.entity != 'category') continue;
        final fields = jsonDecode(row.fieldValues) as Map<String, dynamic>
          ..remove('parentId');
        await (b.db.update(
          b.db.syncMeta,
        )..where((m) => m.recordId.equals(row.recordId))).write(
          SyncMetaCompanion(
            fieldValues: Value(jsonEncode(fields)),
            serverRev: const Value(null),
          ),
        );
      }
      await b.db
          .update(b.db.categories)
          .write(const CategoriesCompanion(parentId: Value(null)));
      await b.db.delete(b.db.settings).go();
      b.restart();
      await b.sync();
      expect((await tree(b))['Jardin'], 'Famille');
      await a.sync();
      expect((await tree(a))['Jardin'], 'Famille');
      expect(await b.conflicts(), isEmpty);
    });
  });

  test(
    'offline edits of different fields on both devices are merged',
    () async {
      final created = await meeting(a);
      await a.sync();
      await b.sync();

      a.now += 10;
      await a.events.update(created.copyWith(title: 'Réunion projet'));
      b.now += 20;
      final onB = (await b.events.findById(created.id))!;
      await b.events.update(onB.copyWith(location: () => 'Salle B'));

      await a.sync();
      await b.sync(); // conflict on push → fetch, merge, push again
      await a.sync();

      for (final device in [a, b]) {
        final event = (await device.events.findById(created.id))!;
        expect(event.title, 'Réunion projet', reason: device.name);
        expect(event.location, 'Salle B', reason: device.name);
        expect(await device.conflicts(), isEmpty, reason: device.name);
      }
    },
  );

  test(
    'the same field changed on both devices is a conflict for the user',
    () async {
      final created = await meeting(a);
      await a.sync();
      await b.sync();

      await a.events.update(created.copyWith(title: 'Dentiste'));
      b.now += 5000; // B's change is more recent
      final onB = (await b.events.findById(created.id))!;
      await b.events.update(onB.copyWith(title: 'Orthodontiste'));

      await a.sync();
      await b.sync();
      await a.sync();

      final conflict = (await b.conflicts()).single;
      expect(conflict.field, 'title');
      expect(conflict.localValue, '"Orthodontiste"');
      expect(conflict.remoteValue, '"Dentiste"');
      // Both devices converge on the provisional (most recent) value.
      expect((await a.events.findById(created.id))!.title, 'Orthodontiste');
      expect((await b.events.findById(created.id))!.title, 'Orthodontiste');
    },
  );

  test('the user choice in a conflict wins on every device', () async {
    final created = await meeting(a);
    await a.sync();
    await b.sync();
    await a.events.update(created.copyWith(title: 'Dentiste'));
    b.now += 5000;
    final onB = (await b.events.findById(created.id))!;
    await b.events.update(onB.copyWith(title: 'Orthodontiste'));
    await a.sync();
    await b.sync();

    // On B, keep the other device's value (the older one).
    final conflict = (await b.conflicts()).single;
    await ConflictResolver(
      b.db,
      b.recorder,
    ).resolve(conflict, keepLocal: false);
    expect(await b.conflicts(), isEmpty);
    await b.sync();
    await a.sync();
    expect((await a.events.findById(created.id))!.title, 'Dentiste');
    expect((await b.events.findById(created.id))!.title, 'Dentiste');
  });

  group('two devices send at the same moment', () {
    late CalendarEvent event;
    setUp(() async {
      event = await a.events.create(
        title: 'Cours',
        start: DateTime.utc(2026, 3, 2, 9),
        end: DateTime.utc(2026, 3, 2, 10),
        timeZone: 'UTC',
      );
      await a.sync();
      await b.sync();
    });

    test('the latest change stays, even covered by an older one', () async {
      final before = a.now += 1000;
      a.now += 1000;
      await a.events.update(event.copyWith(title: 'Cours de danse'));
      await a.sync();
      remote.cover('event', event.id, {
        'title': ('Cours de chant', before),
        'location': ('Salle 2', a.now + 1000),
      });
      for (final device in [a, b, a]) {
        await device.sync();
      }
      for (final device in [a, b]) {
        final seen = (await device.all()).single;
        expect((seen.title, seen.location), ('Cours de danse', 'Salle 2'));
        expect(await device.conflicts(), isEmpty);
      }
      final pushed = remote.pushCalls;
      await a.sync();
      await b.sync();
      expect(remote.pushCalls, pushed, reason: 'Nothing left to say');
    });

    test('brought back after an older deletion: it stays', () async {
      await a.events.delete(event.id);
      final deleted = a.now;
      await a.sync();
      a.now += 1000;
      await a.events.restore(event.id);
      await a.sync();
      remote.cover('event', event.id, {'_deleted': (true, deleted)});
      for (final device in [a, b, a]) {
        await device.sync();
      }
      expect((await a.all()).single.title, 'Cours');
      expect((await b.all()).single.title, 'Cours');
    });
  });

  test('a deletion propagates', () async {
    final created = await meeting(a);
    await a.sync();
    await b.sync();
    await a.events.delete(created.id);
    await a.sync();
    await b.sync();
    expect(await b.all(), isEmpty);
    expect(await b.conflicts(), isEmpty);
  });

  test('deleted on A while edited on B: kept, and flagged', () async {
    final created = await meeting(a);
    await a.sync();
    await b.sync();
    await a.events.delete(created.id);
    final onB = (await b.events.findById(created.id))!;
    await b.events.update(onB.copyWith(title: 'Réunion (déplacée)'));

    await a.sync();
    await b.sync();
    await a.sync();

    expect((await b.conflicts()).single.field, '_deleted');
    for (final device in [a, b]) {
      expect(
        (await device.events.findById(created.id))?.title,
        'Réunion (déplacée)',
        reason: device.name,
      );
    }
  });

  test('changes made offline are queued, survive a restart and are sent '
      'when the network is back', () async {
    remote.offline = true;
    final created = await meeting(a);
    await expectLater(a.sync(), throwsException);
    expect(await a.engine.pendingCount(), greaterThan(0));

    a.restart();
    expect(await a.engine.pendingCount(), greaterThan(0));
    remote.offline = false;
    await a.sync();
    expect(await a.engine.pendingCount(), 0);

    await b.sync();
    expect((await b.all()).single.id, created.id);
  });

  test('the app keeps working locally while the cloud is down', () async {
    remote.offline = true;
    final created = await meeting(a);
    await a.events.update(created.copyWith(title: 'Hors ligne'));
    expect((await a.all()).single.title, 'Hors ligne');
  });

  test('a recurring series with an overridden occurrence syncs', () async {
    await a.events.create(
      title: 'Cours',
      start: DateTime.utc(2026, 1, 5, 18),
      end: DateTime.utc(2026, 1, 5, 19),
      timeZone: 'UTC',
      rrule: 'FREQ=WEEKLY;COUNT=4',
    );
    final second = (await a.all())[1];
    await a.events.saveOccurrence(
      second.copyWith(title: 'Cours (salle B)'),
      SeriesScope.thisOccurrence,
    );
    await a.sync();
    await b.sync();
    expect((await b.all()).map((e) => e.title), [
      'Cours',
      'Cours (salle B)',
      'Cours',
      'Cours',
    ]);
  });

  test(
    'syncing again re-reads the overlap without changing anything',
    () async {
      await meeting(a);
      await a.sync();
      await b.sync();
      final report = await b.sync();
      expect(report.pulled, 0);
      expect(report.pushed, 0);
    },
  );

  test('an event whose category was not pulled still syncs', () async {
    final category = await a.categories.create(name: '6 Month', color: 1);
    final event = await a.events.create(
      title: 'Planning',
      categoryId: category.id,
      start: DateTime.utc(2026, 11, 10, 9),
      end: DateTime.utc(2026, 11, 10, 10),
      timeZone: 'UTC',
    );
    await a.sync();
    await a.events.update(event.copyWith(title: 'Planning et démarrage'));
    await a.sync();
    // B missed the category (its cursor is past it), not the event.
    final categoryRev = (await remote.fetch('category', category.id))!.rev;
    await b.db
        .into(b.db.settings)
        .insert(
          SettingsCompanion.insert(
            key: 'sync_cursor',
            value: '${categoryRev + SyncEngine.overlap}',
          ),
        );
    await b.sync();
    final events = await b.all();
    expect(events.single.title, 'Planning et démarrage');
    expect(events.single.categoryId, category.id);
  });

  test('an event whose category is nowhere still syncs, without it', () async {
    await a.db.customStatement('PRAGMA foreign_keys = OFF');
    final event = await a.events.create(
      title: 'Orphelin',
      categoryId: 'gone',
      start: DateTime.utc(2026, 11, 10, 9),
      end: DateTime.utc(2026, 11, 10, 10),
      timeZone: 'UTC',
    );
    await a.sync();
    await b.sync();
    expect((await b.all()).single.title, 'Orphelin');
    expect((await b.all()).single.categoryId, isNull);
    // The category stays in what is synchronized.
    final meta = await (b.db.select(
      b.db.syncMeta,
    )..where((m) => m.recordId.equals(event.id))).getSingle();
    expect(meta.fieldValues, contains('"categoryId":"gone"'));
  });

  test('a type refused by the server does not block the others', () async {
    remote.refused = {'category'};
    await a.categories.create(name: 'Nouvelle', color: 1);
    await meeting(a);
    await expectLater(a.sync(), throwsException);
    // The event went through; the categories wait for a server update
    // (B's default categories too).
    await expectLater(b.sync(), throwsException);
    expect((await b.all()).single.title, 'Réunion');
    remote.refused = {};
    await a.sync();
    final dirty = await (a.db.select(
      a.db.syncMeta,
    )..where((m) => m.dirty.equals(true))).get();
    expect(dirty, isEmpty);
  });

  test('records are pushed in batches, one call per batch', () async {
    await a.db.batch((batch) {
      for (var i = 0; i < 250; i++) {
        batch.insert(
          a.db.events,
          EventsCompanion.insert(
            id: 'e$i',
            title: 'E$i',
            startUtc: 0,
            endUtc: 1,
            timeZone: 'UTC',
            createdAt: 0,
            updatedAt: 0,
            searchText: Value('e$i'),
          ),
        );
      }
    });
    await a.sync();
    // 250 events by 100, then the 4 default categories (one type per call).
    expect(remote.pushCalls, 4);
    await b.sync();
    expect(await b.db.select(b.db.events).get().then((r) => r.length), 250);
  });
}
