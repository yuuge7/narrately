/// Totals over the weeks and months of `listening_history`.
library;

/// The key `listening_history` stores a day under.
String dayKey(DateTime date) =>
    DateTime(date.year, date.month, date.day).toIso8601String().split('T')[0];

class PeriodSummary {
  final int seconds;

  /// Days on which anything at all was listened to.
  final int activeDays;

  /// Days on which the daily goal was reached.
  final int goalDays;

  const PeriodSummary({
    this.seconds = 0,
    this.activeDays = 0,
    this.goalDays = 0,
  });
}

class DayListening {
  final DateTime date;
  final int seconds;
  final bool goalReached;

  const DayListening(this.date, this.seconds, this.goalReached);
}

class ListeningSummary {
  final PeriodSummary thisWeek;
  final PeriodSummary lastWeek;
  final PeriodSummary thisMonth;
  final PeriodSummary lastMonth;

  /// The seven days ending today, oldest first.
  final List<DayListening> lastSevenDays;

  const ListeningSummary({
    required this.thisWeek,
    required this.lastWeek,
    required this.thisMonth,
    required this.lastMonth,
    required this.lastSevenDays,
  });

  /// Seconds a day over the last week, quiet days included.
  int get averageDailySeconds {
    if (lastSevenDays.isEmpty) return 0;
    var total = 0;
    for (final day in lastSevenDays) {
      total += day.seconds;
    }
    return total ~/ lastSevenDays.length;
  }

  /// The pace a "finished in N days" estimate is built on, or null when
  /// there is not enough listening to call it a pace.
  ///
  /// The average runs from the first day in the week that anything was
  /// listened to, not from the start of the week: someone who installed the
  /// app yesterday has not had five idle days. And one day is not a pace —
  /// on the first day the figure would be whatever happened to be listened
  /// to so far this morning.
  int? get recentDailySeconds {
    final first = lastSevenDays.indexWhere((day) => day.seconds > 0);
    if (first == -1) return null;

    final days = lastSevenDays.length - first;
    if (days < 2) return null;

    var total = 0;
    for (final day in lastSevenDays.skip(first)) {
      total += day.seconds;
    }
    return total ~/ days;
  }

  /// This week against the last, as a signed fraction: 0.25 is a quarter
  /// more. Null when last week was empty and there is nothing to compare to.
  double? get weekOverWeek {
    if (lastWeek.seconds <= 0) return null;
    return (thisWeek.seconds - lastWeek.seconds) / lastWeek.seconds;
  }
}

/// [secondsByDay] and [goalByDay] are keyed as [dayKey] produces.
///
/// Weeks start on Monday, which is what both a Romanian and a British reader
/// expect of a calendar.
ListeningSummary summarizeListening(
  Map<String, int> secondsByDay,
  Map<String, bool> goalByDay,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);

  PeriodSummary between(DateTime first, DateTime last) {
    var seconds = 0;
    var activeDays = 0;
    var goalDays = 0;

    // Stepping by calendar day rather than by 24 hours keeps a daylight
    // saving change from skipping or repeating a date.
    for (var day = first;
        !day.isAfter(last);
        day = DateTime(day.year, day.month, day.day + 1)) {
      final key = dayKey(day);
      final listened = secondsByDay[key] ?? 0;
      seconds += listened;
      if (listened > 0) activeDays++;
      if (goalByDay[key] ?? false) goalDays++;
    }

    return PeriodSummary(
      seconds: seconds,
      activeDays: activeDays,
      goalDays: goalDays,
    );
  }

  final weekStart =
      DateTime(today.year, today.month, today.day - (today.weekday - 1));
  final lastWeekStart =
      DateTime(weekStart.year, weekStart.month, weekStart.day - 7);
  final lastWeekEnd =
      DateTime(weekStart.year, weekStart.month, weekStart.day - 1);

  final monthStart = DateTime(today.year, today.month, 1);
  final lastMonthStart = DateTime(today.year, today.month - 1, 1);
  final lastMonthEnd = DateTime(today.year, today.month, 0);

  final lastSevenDays = <DayListening>[
    for (var back = 6; back >= 0; back--)
      () {
        final day = DateTime(today.year, today.month, today.day - back);
        final key = dayKey(day);
        return DayListening(
          day,
          secondsByDay[key] ?? 0,
          goalByDay[key] ?? false,
        );
      }(),
  ];

  return ListeningSummary(
    thisWeek: between(weekStart, today),
    lastWeek: between(lastWeekStart, lastWeekEnd),
    thisMonth: between(monthStart, today),
    lastMonth: between(lastMonthStart, lastMonthEnd),
    lastSevenDays: lastSevenDays,
  );
}
