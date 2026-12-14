import 'package:flutter_test/flutter_test.dart';
import 'package:poulplan/domain/calendar/follow_up.dart';
import 'package:poulplan/domain/entities/calendar_event.dart';

void main() {
  CalendarEvent event(String id, {String? threadId, String? seriesId}) =>
      CalendarEvent(
        id: id,
        title: id,
        start: DateTime.utc(2026, 12, 14, 9),
        end: DateTime.utc(2026, 12, 14, 10),
        timeZone: 'Europe/Paris',
        threadId: threadId,
        seriesId: seriesId,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );

  group('numbered title', () {
    test('the first follow-up is number 2', () {
      expect(followUpTitle('Garage', ['Garage']), 'Garage (2)');
    });

    test('numbers go on after the highest of the chain', () {
      expect(
        followUpTitle('Garage', ['Garage', 'Garage (2)', 'Garage (3)']),
        'Garage (4)',
      );
      // From a later visit: same numbering.
      expect(
        followUpTitle('Garage (2)', ['Garage', 'Garage (2)', 'Garage (3)']),
        'Garage (4)',
      );
    });

    test('a renamed or deleted visit does not break the numbering', () {
      expect(
        followUpTitle('Garage (2)', ['Contrôle technique', 'Garage (2)']),
        'Garage (3)',
      );
      expect(followUpTitle('Garage (5)', const []), 'Garage (6)');
    });

    test('base title and number', () {
      expect(followUpBaseTitle('  Kiné (12) '), 'Kiné');
      expect(followUpNumber('Kiné (12)'), 12);
      expect(followUpBaseTitle('Kiné'), 'Kiné');
      expect(followUpNumber('Kiné'), 1);
      // Parentheses that are not a number stay in the title.
      expect(followUpTitle('Réunion (projet)', const []), 'Réunion (projet) (2)');
    });
  });

  group('chain', () {
    test('root: the thread, else the series, else the event itself', () {
      expect(threadRootOf(event('a')), 'a');
      expect(threadRootOf(event('b', threadId: 'a')), 'a');
      expect(threadRootOf(event('s@123', seriesId: 's')), 's');
      expect(threadRootOf(event('s@123')), 's');
      expect(
        threadRootOf(event('s@123', seriesId: 's', threadId: 'x')),
        'x',
      );
    });

    test('the history lists the other events only', () {
      final chain = [
        event('a'),
        event('b', threadId: 'a'),
        event('c', threadId: 'a'),
      ];
      expect(
        otherLinkedEvents(chain, chain[1]).map((e) => e.id),
        ['a', 'c'],
      );
      // An occurrence of the root series does not list its own series.
      final series = [event('s'), event('f', threadId: 's')];
      expect(
        otherLinkedEvents(series, event('s@1', seriesId: 's')).map((e) => e.id),
        ['f'],
      );
    });
  });
}
