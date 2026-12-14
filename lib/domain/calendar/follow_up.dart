import '../entities/calendar_event.dart';

/// Follow-ups (« Revenir… »): an appointment that needs another visit gets a
/// new event on another day, linked to it, while the first one stays where it
/// was (its history is kept). Linked events form a chain identified by the id
/// of its first event (the « root »), stored in [CalendarEvent.threadId] of
/// every other event of the chain.

/// Root of the chain [event] belongs to: its [CalendarEvent.threadId] for a
/// follow-up, else its series (an occurrence continues its series), else
/// itself.
String threadRootOf(CalendarEvent event) =>
    event.threadId ??
    event.seriesId ??
    // A generated occurrence (`<series>@<ms>`) without its series id.
    event.id.split('@').first;

final _numbered = RegExp(r'^(.*\S)\s+\((\d+)\)$');

/// [title] without a trailing visit number: « Garage (2) » → « Garage ».
String followUpBaseTitle(String title) {
  final match = _numbered.firstMatch(title.trim());
  return match == null ? title.trim() : match.group(1)!;
}

/// Visit number written at the end of [title], 1 when there is none.
int followUpNumber(String title) {
  final match = _numbered.firstMatch(title.trim());
  return match == null ? 1 : int.parse(match.group(2)!);
}

/// Title of a new follow-up of [title], numbered after the highest number
/// among the [chainTitles] (the titles of the events already in the chain):
/// « Garage » → « Garage (2) », then « Garage (3) »…
String followUpTitle(String title, Iterable<String> chainTitles) {
  var highest = followUpNumber(title);
  for (final t in chainTitles) {
    final n = followUpNumber(t);
    if (n > highest) highest = n;
  }
  return '${followUpBaseTitle(title)} (${highest + 1})';
}

/// The events of [chain] (see `threadRootOf`) other than [event] and its
/// series: what the « Historique » tab of [event] lists.
List<CalendarEvent> otherLinkedEvents(
  Iterable<CalendarEvent> chain,
  CalendarEvent event,
) {
  final own = {event.id, event.id.split('@').first, ?event.seriesId};
  return [
    for (final e in chain)
      if (!own.contains(e.id)) e,
  ];
}
