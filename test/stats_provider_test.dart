import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/user_stats.dart';
import 'package:narrately/providers/database_provider.dart';
import 'package:narrately/providers/stats_provider.dart';
import 'package:narrately/services/listening_summary.dart';

import 'widget_test.dart' show MockDatabaseService;

class _Database extends MockDatabaseService {
  UserStats stats = UserStats(lastListenedDate: dayKey(DateTime.now()));

  @override
  Future<UserStats> getUserStats() async => stats;

  @override
  Future<UserStats> modifyUserStats(
    UserStats Function(UserStats current) change,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    return stats = change(stats);
  }
}

void main() {
  group('startOfDay', () {
    const stats = UserStats(
      lastListenedDate: '2026-03-28',
      currentStreak: 5,
      longestStreak: 9,
      secondsListenedToday: 1000,
      goalReachedToday: true,
    );

    test('keeps the streak when yesterday reached the goal', () {
      final next = startOfDay(
        stats,
        {'2026-03-28': true},
        // Just after midnight, the day the clocks go forward in Europe.
        DateTime(2026, 3, 29, 0, 30),
      );
      expect(next.currentStreak, 5);
      expect(next.secondsListenedToday, 0);
      expect(next.goalReachedToday, isFalse);
      expect(next.lastListenedDate, '2026-03-29');
    });

    test('breaks the streak after a missed day', () {
      final next =
          startOfDay(stats, {'2026-03-28': true}, DateTime(2026, 3, 30, 12));
      expect(next.currentStreak, 0);
      expect(next.longestStreak, 9);
    });

    test('changes nothing on the same day', () {
      final next =
          startOfDay(stats, {'2026-03-28': true}, DateTime(2026, 3, 28, 23));
      expect(identical(next, stats), isTrue);
    });
  });

  test('listening time added at the same moment is all counted', () async {
    final db = _Database();
    final container = ProviderContainer(
      overrides: [databaseServiceProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(statsProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await Future.wait([
      notifier.addListenTime(5),
      notifier.setFontSize(22),
      notifier.addListenTime(5),
      notifier.addListenTime(3),
    ]);

    expect(db.stats.secondsListenedToday, 13);
    expect(db.stats.preferredFontSize, 22);
  });

  test('a day that began in the background is picked up', () async {
    final db = _Database();
    final container = ProviderContainer(
      overrides: [databaseServiceProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(statsProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    db.stats = const UserStats(
      lastListenedDate: '2020-01-01',
      secondsListenedToday: 600,
    );
    notifier.updateStats(db.stats);
    await notifier.refreshDay();

    final stats = container.read(statsProvider).stats!;
    expect(stats.secondsListenedToday, 0);
    expect(stats.lastListenedDate, dayKey(DateTime.now()));
  });
}
