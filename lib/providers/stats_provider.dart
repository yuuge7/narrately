import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/user_stats.dart';
import '../services/listening_summary.dart';
import 'database_provider.dart';

class StatsState {
  final UserStats? stats;
  final bool isLoading;
  final Map<String, bool> history; // Date string -> goalReached

  /// Seconds listened on each recent day, keyed like [history].
  final Map<String, int> secondsByDay;

  /// Every second ever listened, across the whole history.
  final int totalSeconds;

  const StatsState({
    this.stats,
    this.isLoading = true,
    this.history = const {},
    this.secondsByDay = const {},
    this.totalSeconds = 0,
  });

  StatsState copyWith({
    UserStats? stats,
    bool? isLoading,
    Map<String, bool>? history,
    Map<String, int>? secondsByDay,
    int? totalSeconds,
  }) {
    return StatsState(
      stats: stats ?? this.stats,
      isLoading: isLoading ?? this.isLoading,
      history: history ?? this.history,
      secondsByDay: secondsByDay ?? this.secondsByDay,
      totalSeconds: totalSeconds ?? this.totalSeconds,
    );
  }

  /// Totals by week and month, and the pace of the last seven days.
  ListeningSummary get summary =>
      summarizeListening(secondsByDay, history, DateTime.now());
}

/// [stats] as they stand on the day of [now].
///
/// The streak survives only if the goal was met today or yesterday. Reading
/// that from [goalByDay], the listening history, is what makes a missed day
/// break the chain: `lastListenedDate` moves on every launch. Returns [stats]
/// itself when there is nothing to change.
UserStats startOfDay(
  UserStats stats,
  Map<String, bool> goalByDay,
  DateTime now,
) {
  final today = dayKey(now);
  // By calendar day: 24 hours back can land two dates away, or on the same
  // one, when the clocks change.
  final yesterday = dayKey(DateTime(now.year, now.month, now.day - 1));

  var updated = stats;
  final kept = (goalByDay[today] ?? false) || (goalByDay[yesterday] ?? false);
  if (!kept && stats.currentStreak > 0) {
    updated = updated.copyWith(currentStreak: 0);
  }
  if (stats.lastListenedDate != today) {
    updated = updated.copyWith(
      lastListenedDate: today,
      secondsListenedToday: 0,
      goalReachedToday: false,
    );
  }
  return updated;
}

class StatsNotifier extends Notifier<StatsState> {
  @override
  StatsState build() {
    _queued(_init);
    return const StatsState();
  }

  /// Enough days to cover this month and the whole of the one before it.
  static const int _historyDays = 62;

  static String _dayKey(DateTime date) => dayKey(date);

  /// Everything that reads or changes the stats takes its turn. Each one ends
  /// by publishing what it read, and two at once would let the older reading
  /// be published last.
  Future<void> _lastWrite = Future.value();

  Future<void> _queued(Future<void> Function() work) {
    final write = _lastWrite.then((_) => work());
    // The caller hears about a failure; the next in line must not.
    _lastWrite = write.catchError((Object _) {});
    return write;
  }

  Future<void> _init() async {
    final db = ref.read(databaseServiceProvider);
    await db.init();

    final historyData = await db.getListeningHistory(_historyDays);
    final Map<String, bool> historyMap = {};
    final Map<String, int> secondsMap = {};
    for (final row in historyData) {
      final date = row['date'] as String;
      historyMap[date] = (row['goal_reached'] as int) == 1;
      secondsMap[date] = (row['seconds'] as int?) ?? 0;
    }
    final totalSeconds = await db.getTotalListenedSeconds();

    final now = DateTime.now();
    var stats = await db.getUserStats();
    if (!identical(startOfDay(stats, historyMap, now), stats)) {
      stats = await db.modifyUserStats(
        (current) => startOfDay(current, historyMap, now),
      );
    }
    if (!ref.mounted) return;

    historyMap[_dayKey(now)] = stats.goalReachedToday;

    state = state.copyWith(
      stats: stats,
      isLoading: false,
      history: historyMap,
      secondsByDay: secondsMap,
      totalSeconds: totalSeconds,
    );
  }

  /// Starts a new day if one has begun since the stats were last loaded.
  ///
  /// The app can stay alive in the background for days, and until something
  /// was listened to it went on showing yesterday's minutes as today's.
  Future<void> refreshDay() => _queued(_refreshDay);

  Future<void> _refreshDay() async {
    final stats = state.stats;
    if (stats == null || stats.lastListenedDate == _dayKey(DateTime.now())) {
      return;
    }
    await _init();
  }

  Future<void> addListenTime(int seconds) =>
      _queued(() => _addListenTime(seconds));

  Future<void> _addListenTime(int seconds) async {
    if (!ref.mounted || state.stats == null) return;
    await _refreshDay();
    if (!ref.mounted) return;

    final db = ref.read(databaseServiceProvider);
    final todayStr = _dayKey(DateTime.now());

    final updated = await db.modifyUserStats((stats) {
      final total = stats.secondsListenedToday + seconds;
      if (stats.goalReachedToday || total < stats.dailyGoalSeconds) {
        return stats.copyWith(secondsListenedToday: total);
      }
      final streak = stats.currentStreak + 1;
      return stats.copyWith(
        secondsListenedToday: total,
        goalReachedToday: true,
        currentStreak: streak,
        longestStreak: max(streak, stats.longestStreak),
      );
    });
    await db.saveListeningHistory(
      todayStr,
      updated.secondsListenedToday,
      updated.goalReachedToday,
    );
    if (!ref.mounted) return;

    state = state.copyWith(
      stats: updated,
      history: {...state.history, todayStr: updated.goalReachedToday},
      secondsByDay: {
        ...state.secondsByDay,
        todayStr: updated.secondsListenedToday,
      },
      totalSeconds: state.totalSeconds + seconds,
    );
  }

  Future<void> setDailyGoal(int seconds) async {
    await _update((stats) => stats.copyWith(dailyGoalSeconds: seconds));
  }

  Future<void> setFontSize(double size) async {
    await _update((stats) => stats.copyWith(preferredFontSize: size));
  }

  Future<void> setThemeMode(String mode) async {
    await _update((stats) => stats.copyWith(themeMode: mode));
  }

  Future<void> setLibrarySort(String sortKey) async {
    await _update((stats) => stats.copyWith(librarySort: sortKey));
  }

  /// Re-reads everything from the database. Used after a backup is restored,
  /// where the stats in memory belong to the database that was replaced.
  Future<void> reload() {
    state = const StatsState();
    return _queued(_init);
  }

  void updateStats(UserStats newStats) {
    state = state.copyWith(stats: newStats);
  }

  /// Applies one change to the stored `user_stats`, never to the copy held
  /// here: the player writes to the same row, and saving a stale copy put
  /// back whatever it had changed since — a new font size used to wipe the
  /// preferred voice.
  Future<void> _update(UserStats Function(UserStats current) change) {
    return _queued(() async {
      final updated =
          await ref.read(databaseServiceProvider).modifyUserStats(change);
      if (!ref.mounted) return;
      state = state.copyWith(stats: updated);
    });
  }
}

final statsProvider = NotifierProvider<StatsNotifier, StatsState>(() {
  return StatsNotifier();
});
