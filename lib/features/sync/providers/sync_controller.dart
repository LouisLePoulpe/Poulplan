import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:poul_commun/poul_commun.dart';
import 'package:supabase/supabase.dart';

import '../../../core/config/cloud_config.dart';
import '../../../data/attachments/attachment_transfer.dart';
import '../../../data/cloud/cloud_session.dart';
import '../../../data/cloud/poul_remote.dart';
import '../../../data/cloud/supabase_remote.dart';
import '../../../data/db/app_database.dart';
import '../../../data/providers.dart';
import '../../../data/sync/conflict_resolver.dart';
import '../../../data/sync/sync_engine.dart';

enum SyncPhase { disabled, signedOut, idle, syncing, offline }

@immutable
class SyncStatus {
  const SyncStatus({
    required this.phase,
    this.email,
    this.lastSync,
    this.lastError,
  });

  const SyncStatus.disabled() : this(phase: SyncPhase.disabled);

  final SyncPhase phase;
  final String? email;
  final DateTime? lastSync;
  final String? lastError;

  bool get signedIn =>
      phase == SyncPhase.idle ||
      phase == SyncPhase.syncing ||
      phase == SyncPhase.offline;

  SyncStatus copyWith({
    SyncPhase? phase,
    String? Function()? email,
    DateTime? lastSync,
    String? Function()? lastError,
  }) => SyncStatus(
    phase: phase ?? this.phase,
    email: email != null ? email() : this.email,
    lastSync: lastSync ?? this.lastSync,
    lastError: lastError != null ? lastError() : this.lastError,
  );
}

/// Cloud session, only when this build has a cloud configuration.
final cloudSessionProvider = Provider<CloudSession?>((ref) {
  // The PoulApp account replaces it, never both.
  if (ref.watch(accountProvider) != null) return null;
  if (!CloudConfig.isConfigured) return null;
  final session = CloudSession(
    ref.watch(databaseProvider),
    SupabaseClient(CloudConfig.url, CloudConfig.anonKey),
  );
  ref.onDispose(session.dispose);
  return session;
});

final conflictResolverProvider = Provider(
  (ref) => ConflictResolver(
    ref.watch(databaseProvider),
    ref.watch(changeRecorderProvider),
  ),
);

final syncConflictsProvider = StreamProvider<List<SyncConflictRow>>(
  (ref) => ref.watch(conflictResolverProvider).watchAll(),
);

final pendingChangesProvider = StreamProvider<int>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.selectOnly(db.syncMeta)
        ..addColumns([db.syncMeta.recordId])
        ..where(db.syncMeta.dirty.equals(true)))
      .watch()
      .map((rows) => rows.length);
});

/// File transfers of the attachments; the function returns null when not
/// signed in. A function, so that it reads the session when called: the
/// sync controller uses it while it builds its own state.
final attachmentTransferProvider = Provider<AttachmentTransfer? Function()>((
  ref,
) {
  final session = ref.watch(cloudSessionProvider);
  final repository = ref.watch(attachmentRepositoryProvider);
  return () {
    final user = session?.client.auth.currentUser;
    if (session == null || !session.isSignedIn || user == null) return null;
    return AttachmentTransfer(
      repository,
      SupabaseAttachmentRemote(session.client),
      userId: user.id,
    );
  };
});

/// Drives the optional cloud synchronization: after sign-in, a few seconds
/// after each local change, every few minutes and when the app comes back
/// to the foreground. Failures never block local use.
class SyncController extends Notifier<SyncStatus> {
  static const _debounce = Duration(seconds: 3);
  static const _period = Duration(minutes: 5);

  CloudSession? _session;
  PoulAccount? _account;
  PoulRemote? _remote;
  SyncEngine? _engine;
  Timer? _debounceTimer;
  Timer? _periodic;
  bool _running = false;
  bool _again = false;

  @override
  SyncStatus build() {
    _account = ref.watch(accountProvider);
    if (_account != null) return _buildWithAccount(_account!);
    _session = ref.watch(cloudSessionProvider);
    if (_session == null) return const SyncStatus.disabled();
    final recorder = ref.watch(changeRecorderProvider);
    _engine = SyncEngine(
      ref.watch(databaseProvider),
      SupabaseRemote(_session!.client),
      recorder,
    );
    final changes = recorder.changes.listen((_) => _schedule());
    final lifecycle = AppLifecycleListener(onResume: syncNow);
    _periodic = Timer.periodic(_period, (_) => syncNow());
    ref.onDispose(() {
      changes.cancel();
      lifecycle.dispose();
      _periodic?.cancel();
      _debounceTimer?.cancel();
    });
    Future.microtask(_restore);
    return const SyncStatus(phase: SyncPhase.signedOut);
  }

  SyncStatus _buildWithAccount(PoulAccount account) {
    final recorder = ref.watch(changeRecorderProvider);
    _remote = null;
    _engine = null;
    // Offline, the exchanges fail quickly and wait for the next occasion.
    final subscriptions = [
      recorder.changes.listen((_) => _schedule()),
      account.changes.listen((_) => _accountChanged()),
      account.synced.listen((event) {
        if (_remote != null &&
            event.$1 == account.own(PoulRemote.app) &&
            event.$1.hasChanges) {
          unawaited(syncNow());
        }
      }),
    ];
    final lifecycle = AppLifecycleListener(onResume: syncNow);
    _periodic = Timer.periodic(_period, (_) => syncNow());
    ref.onDispose(() {
      for (final s in subscriptions) {
        s.cancel();
      }
      lifecycle.dispose();
      _periodic?.cancel();
      _debounceTimer?.cancel();
    });
    Future.microtask(_accountChanged);
    return const SyncStatus(phase: SyncPhase.signedOut);
  }

  /// Signed in, signed out, or just another name or octopus.
  Future<void> _accountChanged() async {
    final account = _account!;
    if (!ref.mounted) return;
    if (!account.signedIn) {
      _remote = null;
      _engine = null;
      if (state.signedIn) state = const SyncStatus(phase: SyncPhase.signedOut);
      return;
    }
    if (_remote != null) {
      // Changed in PoulPoints.
      if (account.categoriesWaiting(PoulApp.plan)) await syncNow();
      return;
    }
    final remote = _remote = PoulRemote(ref.read(databaseProvider), account);
    await remote.open();
    if (!ref.mounted || _remote != remote) return;
    _engine = SyncEngine(
      ref.read(databaseProvider),
      remote,
      ref.read(changeRecorderProvider),
    );
    state = SyncStatus(phase: SyncPhase.idle, email: account.email);
    await syncNow();
  }

  /// What the others wrote first, then the merge, then what is new here:
  /// two people changing the same field are told so.
  Future<void> _exchange(PoulAccount account) async {
    await account.exchangeOwn(PoulRemote.app);
    account.own(PoulRemote.app).takeChanges();
    await _engine!.sync();
    await _shareCategories(account);
    if (account.own(PoulRemote.app).hasUnsent) {
      await account.exchangeOwn(PoulRemote.app);
    }
  }

  /// The categories are the same as in PoulPoints.
  Future<void> _shareCategories(PoulAccount account) async {
    try {
      await account.exchangePersonal();
    } on AccountException {
      // Something is still on its way: next time.
      return;
    }
    final categories = ref.read(categoryRepositoryProvider);
    final own = account.own(PoulRemote.app);
    CategoryStep? step;
    while (step == null) {
      // What another device agreed upon comes with its categories: both, or
      // what it changed would look like a change made here.
      if (own.takeChanges().isNotEmpty) await _engine!.sync();
      // In one go: a category changed meanwhile waits, and comes after.
      step = await ref.read(databaseProvider).transaction(() async {
        final (:here, :removed) = await categories.toShare();
        if (own.hasChanges) return null;
        final step = account.compareCategories(
          PoulApp.plan,
          here,
          removed: removed,
        );
        if (step.changes.isNotEmpty) await categories.applyShared(step.changes);
        return step;
      });
    }
    if (step.changes.isNotEmpty) await _engine!.sync();
    step.commit();
    if (account.personal.hasUnsent) await account.exchangePersonal();
  }

  Future<void> _restore() async {
    if (await _session!.restore()) {
      state = state.copyWith(
        phase: SyncPhase.idle,
        email: () => _session!.email,
      );
      await syncNow();
    }
  }

  void _schedule() {
    if (!state.signedIn) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, syncNow);
  }

  Future<void> signIn(String email, String password) async {
    await _session!.signIn(email, password);
    state = state.copyWith(
      phase: SyncPhase.idle,
      email: () => _session!.email,
      lastError: () => null,
    );
    await syncNow();
  }

  /// Local data stays on the device.
  Future<void> signOut() async {
    await _session?.signOut();
    state = const SyncStatus(phase: SyncPhase.signedOut);
  }

  Future<void> syncNow() async {
    if (!state.signedIn || _engine == null) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    state = state.copyWith(phase: SyncPhase.syncing);
    try {
      do {
        _again = false;
        if (_account case final account?) {
          await _exchange(account);
        } else {
          await _engine!.sync();
        }
        if (!ref.mounted) return;
      } while (_again);
      await ref.read(attachmentTransferProvider)()?.run();
      state = state.copyWith(
        phase: SyncPhase.idle,
        lastSync: DateTime.now(),
        lastError: () => null,
      );
    } catch (error) {
      if (!ref.mounted) return;
      // Signed out meanwhile.
      if (!state.signedIn || _engine == null) return;
      debugPrint('Sync failed: $error');
      state = state.copyWith(
        phase: SyncPhase.offline,
        lastError: () => '$error',
      );
      // Asked again meanwhile, or files of the others not all there yet.
      if (_again || error is AccountException) _schedule();
    } finally {
      _running = false;
    }
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);

/// Whether files (attachments, backups) can go to the cloud: not yet on the
/// PoulApp server.
final cloudFilesProvider = Provider<bool>(
  (ref) =>
      ref.watch(accountProvider) == null &&
      ref.watch(syncControllerProvider).signedIn,
);
