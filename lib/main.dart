import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:poul_commun/poul_commun.dart';

import 'app.dart';
import 'core/debug/screenshot_extension.dart';
import 'core/platform/desktop_integration.dart';
import 'core/time/device_time_zone.dart';
import 'data/db/app_database.dart';
import 'data/db/connection.dart';
import 'data/sync/change_recorder.dart';
import 'features/reminders/reminder_scheduler.dart';
import 'features/backup/backup_manager.dart';
import 'features/lock/lock_controller.dart';
import 'data/repositories/settings_repository.dart';
import 'features/widgets/widget_exporter.dart';
import 'data/providers.dart';
import 'core/platform/app_directory.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerPoulLicenses();
  await initializeDateFormatting('fr');
  final timeZone = await initTimeZones();
  final database = AppDatabase(openAppDatabaseConnection());
  final clock = await loadHlcClock(database);
  final directory = await appDataDirectory();
  final account = _openAccount(directory);
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(database),
      hlcClockProvider.overrideWithValue(clock),
      initialDeviceTimeZoneProvider.overrideWithValue(timeZone),
      initialLockStateProvider.overrideWithValue(
        await loadLockState(SettingsRepository(database)),
      ),
      appDirectoryProvider.overrideWithValue(directory),
      accountProvider.overrideWithValue(account),
    ],
  );
  registerDebugExtensions(container);
  container.read(deviceTimeZoneWatcherProvider).start();
  final settings = await container
      .read(settingsRepositoryProvider)
      .watch()
      .first;
  await DesktopIntegration.setHideOnClose(settings.runInBackground);
  unawaited(container.read(reminderSchedulerProvider).start());
  container.read(widgetExporterProvider).start();
  container.read(backupManagerProvider).start();
  unawaited(container.read(linuxTrayProvider).start());
  runApp(
    UncontrolledProviderScope(container: container, child: const PoulplanApp()),
  );
}

/// The PoulApp account of this device, when this build has a common server.
/// Whatever goes wrong here, the calendar opens without it.
PoulAccount? _openAccount(Directory directory) {
  try {
    final account = openPoulAccount(directory);
    if (account == null) return null;
    // Nothing goes out while the app is not on screen.
    AppLifecycleListener(
      onPause: () => unawaited(account.stop()),
      onResume: account.start,
    );
    account.start();
    return account;
  } catch (error, stack) {
    debugPrint('PoulApp account: $error\n$stack');
    return null;
  }
}
