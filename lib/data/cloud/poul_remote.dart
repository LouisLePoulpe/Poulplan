import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:poul_synchro/account.dart';

import '../db/app_database.dart';
import '../sync/sync_remote.dart';

const _serverKey = 'sync_server';
const _cursorKey = 'sync_cursor';

/// [SyncRemote] over the person's own encrypted space on the PoulApp server.
///
/// The space is a copy on this device, exchanged by [PoulAccount.exchangeOwn]
/// before and after `SyncEngine.sync`. Each field keeps the version PoulPlan
/// gave it, so that the merge rules and the conflicts shown to the user stay
/// the ones of the app. The arrival numbers (`rev`) only exist on this device.
class PoulRemote implements SyncRemote {
  PoulRemote(this._db, this._account);

  static const app = 'plan';

  final AppDatabase _db;
  final PoulAccount _account;

  final _known = <(String, String), ({int rev, String versions})>{};
  var _last = 0;

  Replica get _space => _account.own(app);

  /// To call once per account, before the first synchronization: what was
  /// exchanged with another server says nothing about this one.
  Future<void> open() async {
    final server = 'poulapp:${_space.space.id}';
    Future<String?> read(String key) async => (await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;
    await _db.transaction(() async {
      if (await read(_serverKey) == server) return;
      await _db
          .update(_db.syncMeta)
          .write(
            const SyncMetaCompanion(
              // The base versions stay: two devices that already shared a
              // record know which of them changed it since, and nobody is
              // asked to choose for nothing.
              serverRev: Value(null),
              dirty: Value(true),
            ),
          );
      await (_db.delete(
        _db.settings,
      )..where((s) => s.key.equals(_cursorKey))).go();
      await _db
          .into(_db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(key: _serverKey, value: server),
          );
    });
    // Records already applied keep their number; the others come out as new.
    _known.clear();
    _last = math.max(
      DateTime.now().millisecondsSinceEpoch,
      int.tryParse(await read(_cursorKey) ?? '') ?? 0,
    );
    for (final m in await _db.select(_db.syncMeta).get()) {
      final rev = m.serverRev, base = m.baseVersions;
      if (rev == null || base == null) continue;
      _last = math.max(_last, rev);
      _known[(m.entity, m.recordId)] = (
        rev: rev,
        versions: _fingerprint(
          Map<String, String>.from(jsonDecode(base) as Map),
        ),
      );
    }
  }

  static String _fingerprint(Map<String, String> versions) => jsonEncode([
    for (final field in versions.keys.toList()..sort())
      [field, versions[field]],
  ]);

  RemoteRecord _record(String entity, String id, Map<String, Object?> stored) {
    final fields = <String, Object?>{}, versions = <String, String>{};
    for (final MapEntry(:key, :value) in stored.entries) {
      if (value case [final Object? field, final String version]) {
        fields[key] = field;
        versions[key] = version;
      }
    }
    final seen = _known[(entity, id)], print = _fingerprint(versions);
    final rev = seen?.versions == print ? seen!.rev : ++_last;
    _known[(entity, id)] = (rev: rev, versions: print);
    return RemoteRecord(
      entity: entity,
      id: id,
      data: {'id': id, 'fields': fields, 'versions': versions},
      deleted: fields['_deleted'] == true,
      rev: rev,
    );
  }

  @override
  Future<List<RemoteRecord>> pull(int afterRev, {int limit = 500}) async {
    final all = [
      for (final (entity, id) in _space.known)
        if (_space.get(entity, id) case final stored?)
          _record(entity, id, stored),
    ]..sort((a, b) => a.rev.compareTo(b.rev));
    return all.where((r) => r.rev > afterRev).take(limit).toList();
  }

  @override
  Future<RemoteRecord?> fetch(String entity, String id) async {
    final stored = _space.get(entity, id);
    return stored == null ? null : _record(entity, id, stored);
  }

  @override
  Future<List<PushResult>> push(List<PushItem> items) async {
    final results = <PushResult>[];
    _account.editOwn(app, (own) {
      for (final item in items) {
        final there = own.get(item.entity, item.id);
        if (there != null) {
          final rev = _record(item.entity, item.id, there).rev;
          if (rev != item.baseRev) {
            results.add((
              entity: item.entity,
              id: item.id,
              rev: rev,
              conflict: true,
            ));
            continue;
          }
        }
        final fields = item.data['fields'] as Map;
        final versions = item.data['versions'] as Map;
        own.put(item.entity, item.id, {
          for (final MapEntry(:key, :value) in fields.entries)
            if (versions[key] case final String version)
              '$key': [value, version],
        });
        results.add((
          entity: item.entity,
          id: item.id,
          rev: _record(
            item.entity,
            item.id,
            own.get(item.entity, item.id)!,
          ).rev,
          conflict: false,
        ));
      }
    });
    return results;
  }
}
