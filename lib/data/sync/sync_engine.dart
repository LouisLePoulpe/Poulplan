import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

import '../../domain/sync/hlc.dart';
import '../../domain/sync/merge.dart';
import '../../domain/sync/sync_record.dart';
import '../db/app_database.dart';
import 'change_recorder.dart';
import 'entity_codecs.dart';
import 'sync_remote.dart';

const _cursorKey = 'sync_cursor';

@immutable
class SyncReport {
  const SyncReport({
    required this.pulled,
    required this.pushed,
    required this.conflicts,
  });

  final int pulled;
  final int pushed;
  final int conflicts;

  @override
  String toString() =>
      'SyncReport(pulled: $pulled, pushed: $pushed, conflicts: $conflicts)';
}

/// Local-first synchronization:
/// 1. every local record not yet tracked is recorded (first connection);
/// 2. remote changes since the last cursor are pulled and merged field by
///    field (real conflicts are stored for the user);
/// 3. pending local changes are pushed with optimistic concurrency; a
///    record changed meanwhile on the server is fetched, merged and pushed
///    again.
class SyncEngine {
  SyncEngine(this._db, this._remote, this._recorder);

  final AppDatabase _db;
  final SyncRemote _remote;
  final ChangeRecorder _recorder;

  /// Revisions re-read before the cursor: a transaction with a smaller
  /// revision can commit after a larger one. Re-applying is harmless.
  static const overlap = 100;
  static const _pushBatch = 100;
  static const _maxRounds = 3;
  static const _equality = DeepCollectionEquality();

  HlcClock get _clock => _recorder.clock;

  Future<SyncReport> sync() async {
    await _trackUnrecorded(untouched: false);
    var pulled = await _pull();
    await _trackUnrecorded(untouched: true);
    var pushed = 0;
    for (var round = 0; round < _maxRounds; round++) {
      final result = await _push();
      pushed += result.pushed;
      if (result.conflicts.isEmpty) break;
      for (final (entity, id) in result.conflicts) {
        final remote = await _remote.fetch(entity, id);
        if (remote != null) {
          await _apply(remote);
          pulled++;
        }
      }
    }
    final conflicts = await (_db.selectOnly(
      _db.syncConflicts,
    )..addColumns([countAll()])).map((r) => r.read(countAll())!).getSingle();
    return SyncReport(pulled: pulled, pushed: pushed, conflicts: conflicts);
  }

  /// [untouched]: also the default categories nobody ever changed here. Not
  /// before the first pull: this device knows nothing about them, and must
  /// not speak against what was made of them elsewhere.
  Future<void> _trackUnrecorded({required bool untouched}) async {
    for (final codec in codecs) {
      final tracked =
          await (_db.selectOnly(_db.syncMeta)
                ..addColumns([_db.syncMeta.recordId])
                ..where(_db.syncMeta.entity.equals(codec.entity)))
              .map((r) => r.read(_db.syncMeta.recordId)!)
              .get();
      final ids = (await codec.allIds(_db)).toSet()..removeAll(tracked);
      if (codec.entity == 'category') {
        // Until 1.7.0, a new name or colour was not recorded.
        await _recorder.record(codec.entity, tracked);
        if (!untouched) {
          final rows = await (_db.select(
            _db.categories,
          )..where((c) => c.updatedAt.equals(0))).get();
          ids.removeAll([for (final row in rows) row.id]);
        }
      }
      if (ids.isNotEmpty) await _recorder.record(codec.entity, ids);
    }
  }

  Future<int> _readCursor() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(_cursorKey))).getSingleOrNull();
    return int.tryParse(row?.value ?? '') ?? 0;
  }

  Future<void> _writeCursor(int value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: _cursorKey, value: '$value'),
      );

  Future<int> _pull() async {
    final cursor = await _readCursor();
    var after = cursor > overlap ? cursor - overlap : 0;
    var maxRev = cursor;
    var count = 0;
    while (true) {
      final page = await _remote.pull(after);
      for (final record in page) {
        if (await _apply(record)) count++;
        if (record.rev > maxRev) maxRev = record.rev;
      }
      if (page.length < 500) break;
      after = page.last.rev;
    }
    if (maxRev != cursor) await _writeCursor(maxRev);
    return count;
  }

  Future<SyncMetaRow?> _meta(String entity, String id) =>
      (_db.select(_db.syncMeta)
            ..where((m) => m.entity.equals(entity) & m.recordId.equals(id)))
          .getSingleOrNull();

  Future<bool> _knowsCategory(Map<String, Object?> event) async {
    final id = event['categoryId'];
    return id is! String ||
        await (_db.select(
              _db.categories,
            )..where((c) => c.id.equals(id))).getSingleOrNull() !=
            null;
  }

  /// Applies a remote record locally. Returns false when it was already
  /// known (overlap re-read).
  Future<bool> _apply(RemoteRecord remote) async {
    if (!codecs.any((c) => c.entity == remote.entity)) return false;
    final incoming = SyncRecord.fromPayload(remote.entity, remote.data);
    // An event may arrive before its category (missed pull, category pushed
    // later): the category is fetched first, the network must not hold the
    // database.
    if (remote.entity == 'event' && !await _knowsCategory(incoming.fields)) {
      final id = incoming.fields['categoryId']! as String;
      final category = await _remote.fetch('category', id);
      if (category != null) await _apply(category);
    }
    // In one go: what the person changes meanwhile waits, and comes after.
    return _db.transaction(() => _merge(remote, incoming));
  }

  Future<bool> _merge(RemoteRecord remote, SyncRecord incoming) async {
    final meta = await _meta(remote.entity, remote.id);
    if (meta != null && !meta.dirty && (meta.serverRev ?? -1) >= remote.rev) {
      return false;
    }
    for (final version in incoming.versions.values) {
      _clock.receive(Hlc.parse(version));
    }

    var result = incoming;
    var conflicts = const <FieldConflict>[];
    final versions = meta == null
        ? const <String, String>{}
        : Map<String, String>.from(jsonDecode(meta.versions) as Map);
    // Two devices that send at the same moment: the last one to send covers
    // the other, even with something older. Already sent from here does not
    // mean that it is still there.
    final covered = incoming.versions.entries.any(
      (v) => v.value.compareTo(versions[v.key] ?? '') < 0,
    );
    if (meta != null && (meta.dirty || covered)) {
      final local = SyncRecord(
        entity: remote.entity,
        id: remote.id,
        fields: jsonDecode(meta.fieldValues) as Map<String, dynamic>,
        versions: versions,
      );
      final base = meta.baseVersions == null
          ? null
          : Map<String, String>.from(jsonDecode(meta.baseVersions!) as Map);
      final merged = mergeRecords(local: local, remote: incoming, base: base);
      result = merged.record;
      conflicts = merged.conflicts;
    }
    final stillDirty =
        !_equality.equals(result.fields, incoming.fields) ||
        !_equality.equals(result.versions, incoming.versions);

    // When the cloud does not have the category either, the event is stored
    // without it: the synchronization never stops on it.
    final stored =
        remote.entity == 'event' && !await _knowsCategory(result.fields)
        ? {...result.fields, 'categoryId': null}
        : result.fields;
    await codecFor(remote.entity).write(_db, remote.id, stored);
    await _db
        .into(_db.syncMeta)
        .insertOnConflictUpdate(
          SyncMetaCompanion.insert(
            entity: remote.entity,
            recordId: remote.id,
            fieldValues: jsonEncode(result.fields),
            versions: jsonEncode(result.versions),
            baseVersions: Value(jsonEncode(incoming.versions)),
            serverRev: Value(remote.rev),
            dirty: Value(stillDirty),
          ),
        );
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    for (final c in conflicts) {
      await _db
          .into(_db.syncConflicts)
          .insertOnConflictUpdate(
            SyncConflictsCompanion.insert(
              entity: remote.entity,
              recordId: remote.id,
              field: c.field,
              localValue: jsonEncode(c.localValue),
              remoteValue: jsonEncode(c.remoteValue),
              detectedAt: now,
            ),
          );
    }
    return true;
  }

  Future<({int pushed, List<(String, String)> conflicts})> _push() async {
    var pushed = 0;
    final conflicts = <(String, String)>[];
    final pending = await (_db.select(
      _db.syncMeta,
    )..where((m) => m.dirty.equals(true))).get();
    // One entity type per call: a type the server refuses (older server
    // schema) must not block the others.
    Object? failure;
    StackTrace? failureTrace;
    final byEntity = groupBy(pending, (SyncMetaRow m) => m.entity).values;
    for (final batch in byEntity.expand((rows) => rows.slices(_pushBatch))) {
      final items = [
        for (final m in batch)
          PushItem(
            entity: m.entity,
            id: m.recordId,
            data: SyncRecord(
              entity: m.entity,
              id: m.recordId,
              fields: jsonDecode(m.fieldValues) as Map<String, dynamic>,
              versions: Map<String, String>.from(jsonDecode(m.versions) as Map),
            ).toPayload(),
            deleted: (jsonDecode(m.fieldValues) as Map)[deletedField] == true,
            baseRev: m.serverRev,
          ),
      ];
      final List<PushResult> results;
      try {
        results = await _remote.push(items);
      } catch (error, trace) {
        failure ??= error;
        failureTrace ??= trace;
        continue;
      }
      for (final r in results) {
        if (r.conflict) {
          conflicts.add((r.entity, r.id));
          continue;
        }
        final sent = batch.firstWhere(
          (m) => m.entity == r.entity && m.recordId == r.id,
        );
        // Only clear the flag if nothing changed locally during the push.
        await (_db.update(_db.syncMeta)..where(
              (m) =>
                  m.entity.equals(r.entity) &
                  m.recordId.equals(r.id) &
                  m.versions.equals(sent.versions),
            ))
            .write(
              SyncMetaCompanion(
                baseVersions: Value(sent.versions),
                serverRev: Value(r.rev),
                dirty: const Value(false),
              ),
            );
        pushed++;
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, failureTrace!);
    return (pushed: pushed, conflicts: conflicts);
  }

  /// Number of records waiting to be sent.
  Future<int> pendingCount() =>
      (_db.selectOnly(_db.syncMeta)
            ..addColumns([countAll()])
            ..where(_db.syncMeta.dirty.equals(true)))
          .map((r) => r.read(countAll())!)
          .getSingle();
}
