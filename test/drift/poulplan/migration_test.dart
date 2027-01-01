// dart format width=80
// ignore_for_file: unused_local_variable, unused_import
import 'package:drift/drift.dart' hide isNull;
import 'package:drift_dev/api/migrations_native.dart';
import 'package:poulplan/data/db/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v9.dart' as v9;
import 'generated/schema_v10.dart' as v10;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('simple database migrations', () {
    // These simple tests verify all possible schema updates with a simple (no
    // data) migration. This is a quick way to ensure that written database
    // migrations properly alter the schema.
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      group('from $fromVersion', () {
        // Migrations always go to the latest version (no step-by-step
        // intermediate schemas).
        for (final toVersion
            in versions.skip(i + 1).where((v) => v == versions.last)) {
          test('to $toVersion', () async {
            final schema = await verifier.schemaAt(fromVersion);
            final db = AppDatabase(schema.newConnection());
            await verifier.migrateAndValidate(db, toVersion);
            await db.close();
          });
        }
      });
    }
  });

  test(
    'migration from v1 to the latest keeps events and fills searchText',
    () async {
      const old = v1.EventsData(
        id: 'e1',
        title: 'Fête de Noël',
        description: "À l'école",
        categoryId: null,
        color: null,
        location: 'Lyon',
        videoLink: null,
        busy: 1,
        allDay: 0,
        startUtc: 1000,
        endUtc: 2000,
        timeZone: 'Europe/Paris',
        createdAt: 1,
        updatedAt: 2,
        deletedAt: null,
      );
      const expected = v10.EventsData(
        id: 'e1',
        title: 'Fête de Noël',
        description: "À l'école",
        categoryId: null,
        color: null,
        location: 'Lyon',
        videoLink: null,
        latitude: null,
        longitude: null,
        showInMonth: 1,
        travelMinutes: 0,
        busy: 1,
        allDay: 0,
        startUtc: 1000,
        endUtc: 2000,
        timeZone: 'Europe/Paris',
        rrule: null,
        holidayRule: 'none',
        seriesId: null,
        originalStartUtc: null,
        cancelled: 0,
        recurrenceEndUtc: null,
        reminders: '[]',
        threadId: null,
        searchText: "fete de noel a l'ecole lyon",
        createdAt: 1,
        updatedAt: 2,
        deletedAt: null,
      );

      await verifier.testWithDataIntegrity(
        oldVersion: 1,
        newVersion: 10,
        createOld: v1.DatabaseAtV1.new,
        createNew: v10.DatabaseAtV10.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) => batch.insert(oldDb.events, old),
        validateItems: (newDb) async {
          expect(await newDb.select(newDb.events).get(), [expected]);
        },
      );
    },
  );

  test('what the other devices said of the sub-categories is kept', () async {
    const category = v9.CategoriesData(
      id: 'garden',
      name: 'Jardin',
      color: 1,
      sortOrder: 4,
      createdAt: 1,
      updatedAt: 2,
    );
    v9.SyncMetaData meta(String fields) => v9.SyncMetaData(
      entity: 'category',
      recordId: 'garden',
      fieldValues: fields,
      versions: '{}',
      serverRev: 12,
      dirty: 0,
    );
    await verifier.testWithDataIntegrity(
      oldVersion: 9,
      newVersion: 10,
      createOld: v9.DatabaseAtV9.new,
      createNew: v10.DatabaseAtV10.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) => batch
        ..insert(oldDb.categories, category)
        ..insert(
          oldDb.syncMeta,
          meta('{"name":"Jardin","parentId":"default-family"}'),
        ),
      validateItems: (newDb) async {
        final row = await newDb.select(newDb.categories).getSingle();
        expect(row.name, 'Jardin');
        expect(row.parentId, 'default-family');
        // Read again at the next synchronization.
        final meta = await newDb.select(newDb.syncMeta).getSingle();
        expect(meta.serverRev, isNull);
      },
    );
  });
}
