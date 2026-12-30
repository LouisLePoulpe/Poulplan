import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:poul_commun/poul_commun.dart';

import '../../../../core/format/formatters.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../data/links/linked_events.dart';
import '../../../../domain/calendar/day.dart';
import '../../../../domain/calendar/day_layout.dart';
import '../../../../domain/calendar/event_timing.dart';
import '../../../../domain/calendar/week_lanes.dart';
import '../../../../domain/entities/calendar_event.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../event_editor/presentation/quick_create.dart';
import '../../providers/calendar_providers.dart';
import '../event_actions.dart';
import '../widgets/event_drag_source.dart';
import '../widgets/event_style.dart';
import '../widgets/grid_lines.dart';
import 'month_view.dart' show MonthEventChip;

const _hourHeight = 52.0;
const _gutterWidth = 52.0;
const _allDayRowMaxChips = 3;

/// Day (1 column) and week (7 columns) views on a 24 h time grid. In the day,
/// hours and events fly away under the header; in the week, the days stay
/// above the grid and it only scrolls.
class TimeGridView extends ConsumerStatefulWidget {
  const TimeGridView({super.key, required this.dayCount});

  final int dayCount;

  @override
  ConsumerState<TimeGridView> createState() => _TimeGridViewState();
}

class _TimeGridViewState extends ConsumerState<TimeGridView> {
  // A little before 07:00, so that its label is not cut by the header.
  final _scroll = ScrollController(initialScrollOffset: 7 * _hourHeight - 12);
  Timer? _clock;
  DateTime _now = DateTime.now().toUtc();

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      setState(() => _now = DateTime.now().toUtc());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final first = widget.dayCount == 1
        ? ref.watch(focusedDayProvider)
        : ref.watch(weekStartProvider);
    final days = List.generate(widget.dayCount, first.addDays);
    final eventsByDay =
        ref
            .watch(eventsByDayProvider((first: days.first, last: days.last)))
            .value ??
        const {};
    final today = ref.watch(todayProvider);
    final toLocal = ref.watch(localTimeProvider);
    final oneDay = days.length == 1;

    final grid = SizedBox(
      height: 24 * _hourHeight,
      child: Stack(
        children: [
          for (var h = 1; h < 24; h++)
            Positioned(
              top: h * _hourHeight - _HourMark.middle,
              left: 0,
              right: 0,
              child: Fly.item(h, _HourMark(h, line: oneDay)),
            ),
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: _gutterWidth),
                for (final day in days)
                  Expanded(
                    child: _DayColumn(
                      day: day,
                      events: (eventsByDay[day] ?? const [])
                          .where((e) => !e.allDay)
                          .toList(),
                      nowMinute: day == today
                          ? () {
                              final local = toLocal(_now);
                              return local.hour * 60 + local.minute;
                            }()
                          : null,
                      hourLines: !oneDay,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    return PoulAbove(
      above: [
        // One day: the title of the screen already says which.
        if (!oneDay) _Header(days: days, today: today),
        _AllDayRow(days: days, eventsByDay: eventsByDay),
        const Divider(height: 1),
      ],
      child: oneDay
          ? PoulScroll(
              controller: _scroll,
              slivers: [SliverToBoxAdapter(child: grid)],
            )
          : SingleChildScrollView(controller: _scroll, child: grid),
    );
  }
}

/// An hour in the margin and, for a single day, its [line] across the page.
class _HourMark extends StatelessWidget {
  const _HourMark(this.hour, {required this.line});

  final int hour;
  final bool line;

  /// From its top to the line.
  static const middle = 8.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _gutterWidth,
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(
              formatMinutes(hour * 60),
              textAlign: TextAlign.end,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        if (line)
          Expanded(
            child: CustomPaint(
              size: const Size.fromHeight(2 * middle),
              painter: _HourPainter(
                hour,
                line: theme.dividerColor,
                pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ),
            ),
          ),
      ],
    );
  }
}

class _HourPainter extends CustomPainter {
  const _HourPainter(this.hour, {required this.line, required this.pixelRatio});

  final int hour;
  final Color line;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    // On the pixel grid of the whole day, as in [_GridPainter].
    final at = hour * _hourHeight;
    final y = snapToPixel(at, pixelRatio) - at + _HourMark.middle;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = line
        ..strokeWidth = 1 / pixelRatio,
    );
  }

  @override
  bool shouldRepaint(_HourPainter old) =>
      old.hour != hour || old.line != line || old.pixelRatio != pixelRatio;
}

class _Header extends ConsumerWidget {
  const _Header({required this.days, required this.today});

  final List<Day> days;
  final Day today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final weekday = DateFormat.E(localeOf(context));
    return Row(
      children: [
        const SizedBox(width: _gutterWidth),
        for (final day in days)
          Expanded(
            child: InkWell(
              onTap: days.length == 1
                  ? null
                  : () {
                      ref.read(focusedDayProvider.notifier).set(day);
                      ref
                          .read(calendarViewProvider.notifier)
                          .select(CalendarViewType.day);
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    Text(
                      weekday.format(day.toLocalMidnight()),
                      style: theme.textTheme.labelSmall,
                    ),
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: day == today
                          ? BoxDecoration(
                              color: scheme.secondaryContainer,
                              shape: BoxShape.circle,
                            )
                          : null,
                      child: Text(
                        '${day.day}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: day == today
                              ? scheme.onSecondaryContainer
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// All-day events (and drop zone to move events by whole days); multi-day
/// ones are drawn as continuous bars over the columns.
class _AllDayRow extends ConsumerWidget {
  const _AllDayRow({required this.days, required this.eventsByDay});

  final List<Day> days;
  final Map<Day, List<CalendarEvent>> eventsByDay;

  static const _chip = 18.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final layout = layoutWeek(
      days,
      eventsByDay,
      ref.watch(localTimeProvider),
      onlyAllDay: true,
    );
    final lanes = layout.laneCount.clamp(0, _allDayRowMaxChips);
    final singlesRows = layout.singles.values.fold(
      0,
      (max, list) => list.length > max ? list.length : max,
    );
    final rows = (lanes + singlesRows).clamp(0, _allDayRowMaxChips);
    final hidden = [
      for (var i = 0; i < days.length; i++)
        layout.spans
            .where(
              (s) => s.lane >= lanes && s.startColumn <= i && s.endColumn >= i,
            )
            .length,
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _gutterWidth,
          child: Padding(
            padding: const EdgeInsets.only(top: 2, right: 6),
            // An icon rather than a cut word (« Jour. »), named for readers.
            child: Align(
              alignment: Alignment.topRight,
              child: Tooltip(
                message: l10n.allDay,
                child: Icon(
                  Icons.wb_sunny_outlined,
                  size: 16,
                  semanticLabel: l10n.allDay,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final columnWidth = constraints.maxWidth / days.length;
              return Stack(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < days.length; i++)
                        Expanded(
                          child: _AllDayCell(
                            day: days[i],
                            singles: layout.singles[days[i]] ?? const [],
                            reservedRows: lanes,
                            totalRows: rows,
                            hiddenSpans: hidden[i],
                            highlight: scheme.primaryContainer.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                    ],
                  ),
                  for (final span in layout.spans)
                    if (span.lane < lanes)
                      Positioned(
                        left: columnWidth * span.startColumn,
                        width:
                            columnWidth *
                            (span.endColumn - span.startColumn + 1),
                        top: 2 + span.lane * _chip,
                        height: _chip,
                        child: MonthEventChip(
                          event: span.event,
                          continuesBefore: span.continuesBefore,
                          continuesAfter: span.continuesAfter,
                        ),
                      ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AllDayCell extends ConsumerWidget {
  const _AllDayCell({
    required this.day,
    required this.singles,
    required this.reservedRows,
    required this.totalRows,
    required this.hiddenSpans,
    required this.highlight,
  });

  final Day day;
  final List<CalendarEvent> singles;
  final int reservedRows;
  final int totalRows;
  final int hiddenSpans;
  final Color highlight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final room = (totalRows - reservedRows).clamp(0, _allDayRowMaxChips);
    final overflow = singles.length > room || hiddenSpans > 0;
    final shown = overflow ? (room - 1).clamp(0, room) : room;
    final more = hiddenSpans + (singles.length - shown).clamp(0, 999);
    return DragTarget<CalendarEvent>(
      onAcceptWithDetails: (details) => saveMovedEvent(
        context,
        ref,
        moveToDay(
          details.data,
          day,
          display: ref.read(displayLocationProvider),
        ),
      ),
      builder: (context, candidates, rejected) => Container(
        constraints: BoxConstraints(
          minHeight: 20 + totalRows * _AllDayRow._chip,
        ),
        color: candidates.isNotEmpty ? highlight : null,
        padding: const EdgeInsets.only(top: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: reservedRows * _AllDayRow._chip),
            for (final e in singles.take(shown)) MonthEventChip(event: e),
            if (overflow && more > 0)
              Text(
                l10n.moreEvents(more),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
      ),
    );
  }
}

class _DayColumn extends ConsumerWidget {
  const _DayColumn({
    required this.day,
    required this.events,
    required this.nowMinute,
    required this.hourLines,
  });

  final Day day;
  final List<CalendarEvent> events;
  final int? nowMinute;

  /// Painted here, or by the [_HourMark]s that fly away.
  final bool hourLines;

  int _minuteAt(double dy) => snapMinutes((dy / _hourHeight * 60).round());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final toLocal = ref.watch(localTimeProvider);
    final positioned = layoutTimedEvents(events, day, toLocal);
    final overlapping = overlappingEventIds(events);

    return DragTarget<CalendarEvent>(
      onAcceptWithDetails: (details) {
        final box = context.findRenderObject()! as RenderBox;
        final local = box.globalToLocal(details.offset);
        saveMovedEvent(
          context,
          ref,
          moveToWallTime(
            details.data,
            day,
            _minuteAt(local.dy),
            display: ref.read(displayLocationProvider),
          ),
        );
      },
      builder: (context, candidates, rejected) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) => showQuickCreate(
          context,
          ref,
          day: day,
          startMinute: _minuteAt(details.localPosition.dy - _hourHeight / 4),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _GridPainter(
                      line: theme.dividerColor,
                      pixelRatio: MediaQuery.devicePixelRatioOf(context),
                      hours: hourLines,
                      highlight: candidates.isNotEmpty
                          ? theme.colorScheme.primaryContainer.withValues(
                              alpha: 0.3,
                            )
                          : null,
                    ),
                  ),
                ),
                for (final p in positioned)
                  for (final (from, to, before) in [
                    (p.blockStart, p.startMinute, true),
                    (p.endMinute, p.blockEnd, false),
                  ])
                    if (to > from)
                      Positioned(
                        top: from / 60 * _hourHeight,
                        height: (to - from) / 60 * _hourHeight,
                        left: width * p.column / p.columns,
                        width: width / p.columns,
                        child: Fly(
                          toLeft: p.column.isEven,
                          child: _TravelTile(
                            event: p.event,
                            before: before,
                            narrow: width / p.columns < 90,
                            height: (to - from) / 60 * _hourHeight,
                          ),
                        ),
                      ),
                for (final p in positioned)
                  Positioned(
                    top: p.startMinute / 60 * _hourHeight,
                    height: (p.endMinute - p.startMinute) / 60 * _hourHeight,
                    left: width * p.column / p.columns,
                    width: width / p.columns,
                    child: Fly(
                      toLeft: p.column.isEven,
                      child: _TimedEventTile(
                        event: p.event,
                        day: day,
                        overlapping: overlapping.contains(p.event.id),
                        joinTop: p.blockStart < p.startMinute,
                        joinBottom: p.blockEnd > p.endMinute,
                        size: Size(
                          width / p.columns,
                          (p.endMinute - p.startMinute) / 60 * _hourHeight,
                        ),
                      ),
                    ),
                  ),
                if (nowMinute != null)
                  Positioned(
                    top: nowMinute! / 60 * _hourHeight - 4,
                    left: 0,
                    right: 0,
                    child: const IgnorePointer(child: Fly(child: _NowLine())),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The « now » line: same look in the app and its widgets.
class _NowLine extends StatelessWidget {
  const _NowLine();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 8,
    child: Stack(
      alignment: Alignment.centerLeft,
      children: [
        Container(height: 2, color: EventStyle.nowColor),
        Container(
          width: 8,
          height: 8,
          decoration: const BoxDecoration(
            color: EventStyle.nowColor,
            shape: BoxShape.circle,
          ),
        ),
      ],
    ),
  );
}

/// Travel time [before] or after an event: the paler end of its box, with
/// the same bar and no gap, so that both read as one activity.
class _TravelTile extends ConsumerWidget {
  const _TravelTile({
    required this.event,
    required this.before,
    required this.narrow,
    required this.height,
  });

  final CalendarEvent event;
  final bool before;

  /// The minutes alone: « Trajet · 2… » would hide them.
  final bool narrow;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final color = eventColor(ref, context, event);
    final l10n = AppLocalizations.of(context);
    final text = l10n.travelBlock(event.travelMinutes);
    return Semantics(
      label: '${event.title}, $text',
      excludeSemantics: true,
      child: GestureDetector(
        // Screen readers open the event from its own tile.
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        onTap: () => openEvent(context, event),
        onDoubleTap: () => createFollowUpOnPickedDay(context, ref, event),
        onSecondaryTapUp: (details) =>
            showEventMenu(context, ref, event, details.globalPosition),
        child: Container(
          margin: EdgeInsets.fromLTRB(1, before ? 1 : 0, 2, before ? 0 : 1),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: EventStyle.travelTint(color, theme.colorScheme.surface),
            borderRadius: EventStyle.corners(
              joinTop: !before,
              joinBottom: before,
              radius: narrow ? EventStyle.smallRadius : EventStyle.radius,
            ),
            border: EventStyle.outline(
              color,
              joinTop: !before,
              joinBottom: before,
            ),
          ),
          // Under about 15 minutes, the block alone.
          child: height < 13
              ? null
              : Text(
                  narrow ? l10n.travelBlockShort(event.travelMinutes) : text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    height: 1,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
        ),
      ),
    );
  }
}

class _TimedEventTile extends ConsumerWidget {
  const _TimedEventTile({
    required this.event,
    required this.day,
    required this.overlapping,
    required this.size,
    this.joinTop = false,
    this.joinBottom = false,
  });

  final CalendarEvent event;
  final Day day;
  final bool overlapping;
  final Size size;

  /// Travel time right above or below: no gap nor rounded corner there.
  final bool joinTop;
  final bool joinBottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = eventColor(ref, context, event);
    final toLocal = ref.watch(localTimeProvider);
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final time = formatEventTimeOnDay(event, day, toLocal);
    final narrow = size.width < 90;
    // About 15 minutes: a smaller title rather than a cut one.
    final tiny = size.height < 20;

    Widget body({bool joinTop = false, bool joinBottom = false}) => Container(
      margin: EdgeInsets.fromLTRB(1, joinTop ? 0 : 1, 2, joinBottom ? 0 : 1),
      padding: EdgeInsets.symmetric(
        horizontal: narrow ? 2 : 7,
        vertical: tiny ? 0 : 2,
      ),
      decoration: BoxDecoration(
        color: EventStyle.tint(color, theme.colorScheme.surface),
        borderRadius: EventStyle.corners(
          joinTop: joinTop,
          joinBottom: joinBottom,
          radius: narrow || tiny ? EventStyle.smallRadius : EventStyle.radius,
        ),
        border: EventStyle.outline(
          color,
          joinTop: joinTop,
          joinBottom: joinBottom,
        ),
      ),
      // Narrow or short tiles: the content is clipped instead of
      // overflowing.
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          maxHeight: double.infinity,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // A sliver of a tile: its title alone.
                        if (size.width >= 32 &&
                            (overlapping || eventIcon(event) != null))
                          Padding(
                            padding: const EdgeInsets.only(right: 2),
                            child: Icon(
                              overlapping
                                  ? Icons.warning_amber_rounded
                                  : eventIcon(event),
                              size: tiny ? 10 : 12,
                              semanticLabel: overlapping
                                  ? l10n.overlapWarning
                                  : null,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            event.title,
                            // Narrow tile: one line, never a word cut in two.
                            maxLines: !narrow && size.height > 40 ? 2 : 1,
                            softWrap: size.width >= 32,
                            // A sliver of a tile: its first letters.
                            overflow: size.width < 32
                                ? TextOverflow.clip
                                : TextOverflow.ellipsis,
                            style: doneStyle(
                              event,
                              tiny
                                  ? theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      height: 1.1,
                                    )
                                  : theme.textTheme.labelMedium,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (size.height > 34 && size.width >= 32 && time != null)
                      Text(
                        narrow ? time.split(' – ').first : time,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: theme.textTheme.labelSmall,
                      ),
                    if (size.height > 60 && event.location != null)
                      Text(
                        event.location!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
              if (size.width >= 32 && sourceOf(event) != null)
                SourcePoulpe(event, size: narrow || tiny ? 14 : 24),
            ],
          ),
        ),
      ),
    );

    return GestureDetector(
      onTap: () => openEvent(context, event),
      // « Revenir… »: the follow-up of this event on another day.
      onDoubleTap: () => createFollowUpOnPickedDay(context, ref, event),
      onSecondaryTapUp: (details) =>
          showEventMenu(context, ref, event, details.globalPosition),
      child: Semantics(
        button: true,
        label: [event.title, ?time].join(', '),
        child: EventDragSource(
          event: event,
          feedback: SizedBox.fromSize(size: size, child: body()),
          child: body(joinTop: joinTop, joinBottom: joinBottom),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.line,
    required this.pixelRatio,
    required this.hours,
    this.highlight,
  });

  final Color line;
  final double pixelRatio;
  final bool hours;
  final Color? highlight;

  @override
  void paint(Canvas canvas, Size size) {
    if (highlight != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = highlight!);
    }
    // One physical pixel, snapped to the pixel grid: crisp and never
    // dropped at fractional positions.
    final paint = Paint()
      ..color = line
      ..strokeWidth = 1 / pixelRatio;
    for (var h = 0; h <= 24; h += hours ? 1 : 24) {
      final y = snapToPixel(h * _hourHeight, pixelRatio);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    final x = snapToPixel(0, pixelRatio);
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.line != line ||
      old.hours != hours ||
      old.highlight != highlight ||
      old.pixelRatio != pixelRatio;
}
