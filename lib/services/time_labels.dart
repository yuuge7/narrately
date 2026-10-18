/// Wording for times and dates shown around the player, the bookmarks and
/// the listening history. Pure functions, so the rules can be tested.
library;

const List<String> _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "7:05", "17:35", "1:04:03". Like a media player's clock, because that is
/// what the seek bar beside it looks like.
String formatClock(Duration duration) {
  final total = duration.inSeconds.abs();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$ss';
  }
  return '$minutes:$ss';
}

DateTime _dateOnly(DateTime t) => DateTime(t.year, t.month, t.day);

int _daysBetween(DateTime earlier, DateTime later) {
  // Through UTC so a daylight-saving change does not make a day 23 hours.
  final a = DateTime.utc(earlier.year, earlier.month, earlier.day);
  final b = DateTime.utc(later.year, later.month, later.day);
  return b.difference(a).inDays;
}

String greetingFor(DateTime now) {
  final hour = now.hour;
  if (hour >= 5 && hour < 12) return 'Good morning';
  if (hour >= 12 && hour < 18) return 'Good afternoon';
  return 'Good evening';
}

/// "Today", "Yesterday", "Thursday", "Sep 12", "Sep 12, 2025".
String relativeDay(DateTime when, DateTime now) {
  final days = _daysBetween(when, now);
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return _weekdays[when.weekday - 1];
  return _calendarDate(when, now);
}

/// The same, abbreviated for the end of a list row: "Today", "Thu".
String shortRelativeDay(DateTime when, DateTime now) {
  final days = _daysBetween(when, now);
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return _weekdays[when.weekday - 1].substring(0, 3);
  return _calendarDate(when, now);
}

String _calendarDate(DateTime when, DateTime now) {
  final date = '${_months[when.month - 1]} ${when.day}';
  return when.year == now.year ? date : '$date, ${when.year}';
}

/// The heading a listening-history entry is filed under. Listening happens
/// in sessions, morning commutes and bedtime chapters, so recent entries are
/// grouped by part of the day rather than by date alone.
String historyGroupLabel(DateTime when, DateTime now) {
  final days = _daysBetween(when, now);
  final hour = when.hour;

  if (days <= 0) {
    if (hour < 5) return 'Last night';
    if (hour < 12) return 'This morning';
    if (hour < 18) return 'This afternoon';
    return 'This evening';
  }
  if (days == 1) return hour >= 18 ? 'Last night' : 'Yesterday';
  return relativeDay(_dateOnly(when), now);
}
