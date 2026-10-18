import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/services/time_labels.dart';

void main() {
  group('formatClock', () {
    test('shows minutes and seconds under an hour', () {
      expect(formatClock(Duration.zero), '0:00');
      expect(formatClock(const Duration(seconds: 7)), '0:07');
      expect(formatClock(const Duration(minutes: 17, seconds: 35)), '17:35');
    });

    test('adds hours once there are any', () {
      expect(
        formatClock(const Duration(hours: 1, minutes: 4, seconds: 3)),
        '1:04:03',
      );
    });

    test('ignores the sign, for remaining time shown as -11:24', () {
      expect(formatClock(const Duration(minutes: -11, seconds: -24)), '11:24');
    });
  });

  group('greetingFor', () {
    test('follows the time of day', () {
      expect(greetingFor(DateTime(2026, 10, 18, 7)), 'Good morning');
      expect(greetingFor(DateTime(2026, 10, 18, 13)), 'Good afternoon');
      expect(greetingFor(DateTime(2026, 10, 18, 21)), 'Good evening');
      expect(greetingFor(DateTime(2026, 10, 18, 2)), 'Good evening');
    });
  });

  group('relativeDay', () {
    final now = DateTime(2026, 10, 18, 12); // A Sunday.

    test('names today and yesterday', () {
      expect(relativeDay(DateTime(2026, 10, 18, 1), now), 'Today');
      expect(relativeDay(DateTime(2026, 10, 17, 23), now), 'Yesterday');
    });

    test('names the weekday within the last week', () {
      expect(relativeDay(DateTime(2026, 10, 15), now), 'Thursday');
      expect(shortRelativeDay(DateTime(2026, 10, 15), now), 'Thu');
    });

    test('falls back to the date, with the year only when it differs', () {
      expect(relativeDay(DateTime(2026, 9, 12), now), 'Sep 12');
      expect(relativeDay(DateTime(2025, 9, 12), now), 'Sep 12, 2025');
    });
  });

  group('historyGroupLabel', () {
    final now = DateTime(2026, 10, 18, 12);

    test('splits today into parts of the day', () {
      expect(historyGroupLabel(DateTime(2026, 10, 18, 8, 15), now), 'This morning');
      expect(historyGroupLabel(DateTime(2026, 10, 18, 14), now), 'This afternoon');
      expect(historyGroupLabel(DateTime(2026, 10, 18, 19), now), 'This evening');
    });

    test('files late evening and small hours under last night', () {
      expect(historyGroupLabel(DateTime(2026, 10, 17, 22, 40), now), 'Last night');
      expect(historyGroupLabel(DateTime(2026, 10, 18, 1, 30), now), 'Last night');
    });

    test('earlier yesterday is just yesterday', () {
      expect(historyGroupLabel(DateTime(2026, 10, 17, 9), now), 'Yesterday');
    });

    test('older entries use the day name or date', () {
      expect(historyGroupLabel(DateTime(2026, 10, 14, 9), now), 'Wednesday');
      expect(historyGroupLabel(DateTime(2026, 8, 1, 9), now), 'Aug 1');
    });
  });
}
