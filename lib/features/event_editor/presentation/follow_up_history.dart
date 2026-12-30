import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:poul_commun/poul_commun.dart';

import '../../../core/format/formatters.dart';
import '../../../core/routing/app_router.dart';
import '../../../domain/calendar/day.dart';
import '../../../domain/calendar/follow_up.dart';
import '../../../domain/entities/calendar_event.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../calendar/providers/calendar_providers.dart';

/// « Historique » tab of the editor: the other events of [event]'s follow-up
/// chain (« Revenir… »), upcoming then past. Tapping one opens it.
class FollowUpHistory extends ConsumerWidget {
  const FollowUpHistory({super.key, required this.event});

  final CalendarEvent event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final chain = ref.watch(eventChainProvider(threadRootOf(event)));
    final linked = otherLinkedEvents(chain.value ?? const [], event);
    if (chain.isLoading && linked.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (linked.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.history,
                size: 48,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 16),
              Text(l10n.historyEmpty, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    final now = DateTime.now().toUtc();
    final upcoming = [
      for (final e in linked)
        if (e.end.isAfter(now)) e,
    ];
    // Most recent first.
    final past = [
      for (final e in linked.reversed)
        if (!e.end.isAfter(now)) e,
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: PoulList(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            if (upcoming.isNotEmpty) ...[
              _Header(l10n.historyUpcoming),
              for (final e in upcoming) _LinkedTile(event: e, past: false),
            ],
            if (past.isNotEmpty) ...[
              _Header(l10n.historyPast),
              for (final e in past) _LinkedTile(event: e, past: true),
            ],
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        label,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _LinkedTile extends ConsumerWidget {
  const _LinkedTile({required this.event, required this.past});

  final CalendarEvent event;
  final bool past;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final toLocal = ref.watch(localTimeProvider);
    final day = event.allDay
        ? Day.fromDateTime(event.start)
        : Day.fromDateTime(toLocal(event.start));
    final time = formatEventTimeOnDay(event, day, toLocal) ?? l10n.allDay;
    return ListTile(
      leading: Icon(past ? Icons.check_circle_outline : Icons.event),
      title: Text(event.title),
      subtitle: Text(
        ['${formatDayLong(context, day)} · $time', ?event.location].join('\n'),
      ),
      isThreeLine: event.location != null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(Routes.event(event.id)),
    );
  }
}
