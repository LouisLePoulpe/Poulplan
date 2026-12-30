import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:poul_commun/poul_commun.dart';

import '../../../core/routing/app_router.dart';

import '../../../data/providers.dart';
import '../../../domain/entities/app_settings.dart';
import '../../../domain/holidays/school_holidays.dart';
import 'reminders_settings.dart';
import '../../lock/presentation/lock_settings.dart';
import '../../../l10n/generated/app_localizations.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final repository = ref.read(settingsRepositoryProvider);
    final weekdayFormat = DateFormat.EEEE(
      Localizations.localeOf(context).toString(),
    );

    return PoulScaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: PoulList(
        padding: const EdgeInsets.only(top: 6, bottom: 32),
        children: [
          PoulGroup(
            title: l10n.cloud,
            children: [
              ListTile(
                leading: const Icon(Icons.cloud_outlined),
                title: Text(l10n.account),
                subtitle: Text(l10n.accountSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.account),
              ),
            ],
          ),
          PoulGroup(
            title: l10n.dataSection,
            children: [
              ListTile(
                leading: const Icon(Icons.settings_backup_restore),
                title: Text(l10n.backupsTitle),
                subtitle: Text(l10n.backupsSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.backups),
              ),
              ListTile(
                leading: const Icon(Icons.storage_outlined),
                title: Text(l10n.storageTitle),
                subtitle: Text(l10n.storageSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.storage),
              ),
              ListTile(
                leading: const Icon(Icons.map_outlined),
                title: Text(l10n.mapsSettings),
                subtitle: Text(l10n.mapsSettingsSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.maps),
              ),
            ],
          ),
          PoulGroup(
            title: l10n.securitySection,
            children: [const LockSettings()],
          ),
          PoulGroup(
            title: l10n.settingsAppearance,
            children: [
              ListTile(
                title: Text(l10n.settingsTheme),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SegmentedButton<AppThemeMode>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: AppThemeMode.system,
                        label: Text(l10n.themeSystem),
                      ),
                      ButtonSegment(
                        value: AppThemeMode.light,
                        label: Text(l10n.themeLight),
                      ),
                      ButtonSegment(
                        value: AppThemeMode.dark,
                        label: Text(l10n.themeDark),
                      ),
                    ],
                    selected: {settings.themeMode},
                    onSelectionChanged: (s) =>
                        repository.setThemeMode(s.single),
                  ),
                ),
              ),
            ],
          ),
          PoulGroup(
            title: l10n.settingsCalendar,
            children: [
              ListTile(
                title: Text(l10n.settingsFirstDayOfWeek),
                trailing: DropdownButton<int>(
                  value: settings.firstDayOfWeek,
                  onChanged: (v) {
                    if (v != null) repository.setFirstDayOfWeek(v);
                  },
                  items: [
                    for (final weekday in const [
                      DateTime.monday,
                      DateTime.saturday,
                      DateTime.sunday,
                    ])
                      DropdownMenuItem(
                        value: weekday,
                        child: Text(
                          toBeginningOfSentenceCase(
                            // 5 January 2026 is a Monday.
                            weekdayFormat.format(
                              DateTime(2026, 1, 4 + weekday),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.label_outline),
                title: Text(l10n.categories),
                subtitle: Text(l10n.settingsCategoriesSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.categories),
              ),
            ],
          ),
          PoulGroup(
            title: l10n.settingsHolidays,
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.flag_outlined),
                title: Text(l10n.settingsShowHolidays),
                value: settings.showHolidays,
                onChanged: repository.setShowHolidays,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.map_outlined),
                title: Text(l10n.settingsAlsaceMoselle),
                subtitle: Text(l10n.settingsAlsaceMoselleSubtitle),
                value: settings.alsaceMoselle,
                onChanged: repository.setAlsaceMoselle,
              ),
              ListTile(
                leading: const Icon(Icons.school_outlined),
                title: Text(l10n.settingsSchoolZone),
                trailing: DropdownButton<String?>(
                  value: settings.schoolZone,
                  onChanged: repository.setSchoolZone,
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text(l10n.noSchoolZone),
                    ),
                    for (final zone in schoolZones)
                      DropdownMenuItem(
                        value: zone,
                        child: Text(
                          zone.length == 1 ? l10n.schoolZone(zone) : zone,
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.cake_outlined),
                title: Text(l10n.birthdays),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(Routes.birthdays),
              ),
            ],
          ),
          PoulGroup(
            title: l10n.settingsReminders,
            children: [const RemindersSettings()],
          ),
          PoulGroup(
            title: l10n.settingsAbout,
            children: [
              ListTile(
                leading: const Poulpe(PoulApp.plan, size: 40),
                title: Text(l10n.appTitle),
                subtitle: Text(l10n.aboutDescription),
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(l10n.aboutLicenses),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: l10n.appTitle,
                  applicationLegalese: 'GPL-3.0-or-later',
                  applicationIcon: const Poulpe(PoulApp.plan, size: 64),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
