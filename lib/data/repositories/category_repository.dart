import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/event_category.dart';
import '../../domain/sync/hlc.dart';
import '../db/app_database.dart';
import '../sync/change_recorder.dart';

class CategoryRepository {
  CategoryRepository(this._db, {DateTime Function()? clock, this.recorder})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;
  final ChangeRecorder? recorder;

  /// Written and dated in one go: nothing that comes from elsewhere can slip
  /// in between and take the place of a change, or its date.
  Future<void> _write(String id, Future<Object?> Function() change) =>
      _db.transaction(() async {
        await change();
        await recorder?.record('category', [id]);
      });
  static const _uuid = Uuid();

  int _now() => _clock().toUtc().millisecondsSinceEpoch;

  /// Each main category, then what is in it.
  Stream<List<EventCategory>> watchAll() {
    final query = _db.select(_db.categories)
      ..where((c) => c.deletedAt.isNull())
      ..orderBy([
        (c) => OrderingTerm.asc(c.sortOrder),
        (c) => OrderingTerm.asc(c.name),
      ]);
    return query.watch().map(
      (rows) => [
        for (final (:category, :inside) in categoryTree(
          rows,
          ref: (r) => r.id,
          parent: (r) => r.parentId,
        ))
          _toEntity(category, inside: inside),
      ],
    );
  }

  Future<EventCategory> create({
    required String name,
    required int color,
    String? parentId,
  }) async {
    final now = _now();
    final maxOrder = _db.categories.sortOrder.max();
    final last = await (_db.selectOnly(
      _db.categories,
    )..addColumns([maxOrder])).map((r) => r.read(maxOrder)).getSingle();
    final row = CategoriesCompanion.insert(
      id: _uuid.v4(),
      name: name,
      color: color,
      sortOrder: Value((last ?? -1) + 1),
      parentId: Value(parentId),
      createdAt: now,
      updatedAt: now,
    );
    await _write(row.id.value, () => _db.into(_db.categories).insert(row));
    return EventCategory(
      id: row.id.value,
      name: name,
      color: color,
      sortOrder: row.sortOrder.value,
      parentId: parentId,
    );
  }

  Future<void> update(EventCategory category) => _write(
    category.id,
    () => (_db.update(_db.categories)..where((c) => c.id.equals(category.id)))
        .write(
          CategoriesCompanion(
            name: Value(category.name),
            color: Value(category.color),
            sortOrder: Value(category.sortOrder),
            parentId: Value(category.parentId),
            updatedAt: Value(_now()),
          ),
        ),
  );

  /// Soft delete. The events of a sub-category go to the one it was in; the
  /// others keep their category id and fall back to the default color. What
  /// was in a main category becomes a main one.
  Future<void> delete(String id) async {
    final now = _now();
    final before = await _parents();
    final freed = [
      for (final MapEntry(:key, :value) in before.entries)
        if (value == id) key,
    ];
    await _db.transaction(() async {
      await (_db.update(_db.categories)..where((c) => c.id.equals(id))).write(
        CategoriesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      await (_db.update(_db.categories)..where((c) => c.id.isIn(freed))).write(
        CategoriesCompanion(parentId: const Value(null), updatedAt: Value(now)),
      );
      final events = await _moveUp([id], before);
      await recorder?.record('category', [id, ...freed]);
      await recorder?.record('event', events.keys);
    });
  }

  /// What each living category is in.
  Future<Map<String, String?>> _parents() async => {
    for (final c in await watchAll().first) c.id: c.parentId,
  };

  /// The events of the sub-categories that go away stay in the category these
  /// were in, unless it goes away too. Returns the category each one left.
  Future<Map<String, String>> _moveUp(
    List<String> gone,
    Map<String, String?> before,
  ) async {
    final living = await _parents(), moved = <String, String>{};
    for (final id in gone) {
      final parent = before[id];
      if (parent == null || !living.containsKey(parent)) continue;
      final rows =
          await (_db.update(_db.events)
                ..where((e) => e.categoryId.equals(id) & e.deletedAt.isNull()))
              .writeReturning(
                EventsCompanion(
                  categoryId: Value(parent),
                  updatedAt: Value(_now()),
                ),
              );
      for (final e in rows) {
        moved[e.id] = id;
      }
    }
    return moved;
  }

  /// As the other apps of the family see them, and when those thrown away
  /// were.
  Future<({List<OwnCategory> here, Map<String, int> removed})> toShare() async {
    // When something was last said about each one, here or elsewhere.
    final said = {
      for (final m in await (_db.select(
        _db.syncMeta,
      )..where((m) => m.entity.equals('category'))).get())
        m.recordId: [
          for (final v in (jsonDecode(m.versions) as Map).values)
            Hlc.parse(v as String).millis,
        ].fold(0, max),
    };
    final gone = await (_db.select(
      _db.categories,
    )..where((c) => c.deletedAt.isNotNull())).get();
    return (
      here: [
        for (final c in await watchAll().first)
          OwnCategory(
            c.id,
            name: c.name,
            color: c.color,
            // Not the ones every new installation starts with.
            chosen: !defaultCategories.any(
              (d) => d.id == c.id && d.color == c.color,
            ),
            parent: c.parentId,
            at: said[c.id] ?? 0,
          ),
      ],
      removed: {for (final c in gone) c.id: said[c.id] ?? 0},
    );
  }

  /// What was changed in another app of the family. Written alike by every
  /// device, order and date included: they have nothing to settle afterwards.
  Future<void> applyShared(List<CategoryChange> changes) async {
    final before = await _parents();
    await _db.transaction(() async {
      for (final c in changes) {
        final row = CategoriesCompanion(
          name: c.removed ? const Value.absent() : Value(c.name),
          color: c.removed ? const Value.absent() : Value(c.color),
          parentId: c.removed ? const Value.absent() : Value(c.parent),
          updatedAt: Value(c.at),
          deletedAt: Value(c.removed ? c.at : null),
        );
        final known = await (_db.update(
          _db.categories,
        )..where((r) => r.id.equals(c.ref))).write(row);
        if (known > 0 || c.removed) continue;
        await _db
            .into(_db.categories)
            .insert(
              row.copyWith(
                id: Value(c.ref),
                createdAt: const Value(0),
                sortOrder: const Value(_sharedOrder),
              ),
            );
      }
      final events = await _moveUp([
        for (final c in changes)
          if (c.removed) c.ref,
      ], before);
      final at = {for (final c in changes) c.ref: c.at};
      await recorder?.record('category', at.keys, at: at);
      await recorder?.record(
        'event',
        events.keys,
        at: events.map((event, left) => MapEntry(event, at[left]!)),
      );
    });
  }

  /// After those created here, by name.
  static const _sharedOrder = 1000;

  static EventCategory _toEntity(CategoryRow r, {required bool inside}) =>
      EventCategory(
        id: r.id,
        name: r.name,
        color: r.color,
        sortOrder: r.sortOrder,
        parentId: inside ? r.parentId : null,
      );
}
