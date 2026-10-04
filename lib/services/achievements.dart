/// Milestones worked out from what has already been recorded.
///
/// Nothing here is stored: an achievement is unlocked when the numbers say
/// so, which means a restored backup or a recalculated streak can never
/// leave a badge out of step with the history behind it.
library;

enum AchievementKind { streak, hours, books, library, languages }

class Achievement {
  final String id;
  final AchievementKind kind;
  final String title;
  final String description;

  /// 0.0 to 1.0 towards unlocking.
  final double progress;

  const Achievement({
    required this.id,
    required this.kind,
    required this.title,
    required this.description,
    required this.progress,
  });

  bool get unlocked => progress >= 1.0;
}

class AchievementInput {
  final int longestStreak;
  final int totalSeconds;
  final int booksFinished;
  final int booksInLibrary;

  /// Seconds listened per primary language subtag.
  final Map<String, int> secondsByLanguage;

  const AchievementInput({
    this.longestStreak = 0,
    this.totalSeconds = 0,
    this.booksFinished = 0,
    this.booksInLibrary = 0,
    this.secondsByLanguage = const {},
  });
}

/// Listening in a language only counts towards the bilingual badge once it
/// adds up to something: a book opened by mistake is not a second language.
const int _bilingualSeconds = 30 * 60;

List<Achievement> achievementsFor(AchievementInput input) {
  double towards(num value, num target) =>
      target <= 0 ? 1.0 : (value / target).clamp(0.0, 1.0).toDouble();

  final hours = input.totalSeconds / 3600;

  final languages = input.secondsByLanguage.values
      .where((seconds) => seconds >= _bilingualSeconds)
      .length;
  // Progress towards the second language is how far the runner-up has got.
  final sorted = input.secondsByLanguage.values.toList()
    ..sort((a, b) => b.compareTo(a));
  final secondLanguage = sorted.length >= 2 ? sorted[1] : 0;

  return [
    for (final (days, title) in const [
      (3, 'Warming up'),
      (7, 'A full week'),
      (30, 'Monthly habit'),
      (100, 'Hundred days'),
    ])
      Achievement(
        id: 'streak_$days',
        kind: AchievementKind.streak,
        title: title,
        description: 'Reach a $days-day streak',
        progress: towards(input.longestStreak, days),
      ),
    for (final (target, title) in const [
      (1, 'First hour'),
      (10, 'Ten hours in'),
      (50, 'Fifty hours'),
      (100, 'Hundred hours'),
    ])
      Achievement(
        id: 'hours_$target',
        kind: AchievementKind.hours,
        title: title,
        description: target == 1
            ? 'Listen for an hour in total'
            : 'Listen for $target hours in total',
        progress: towards(hours, target),
      ),
    for (final (target, title) in const [
      (1, 'First ending'),
      (5, 'Five finished'),
      (10, 'Ten finished'),
      (25, 'Well read'),
    ])
      Achievement(
        id: 'books_$target',
        kind: AchievementKind.books,
        title: title,
        description: target == 1 ? 'Finish a book' : 'Finish $target books',
        progress: towards(input.booksFinished, target),
      ),
    Achievement(
      id: 'library_10',
      kind: AchievementKind.library,
      title: 'Collector',
      description: 'Keep 10 books in your library',
      progress: towards(input.booksInLibrary, 10),
    ),
    Achievement(
      id: 'languages_2',
      kind: AchievementKind.languages,
      title: 'Poliglot',
      description: 'Listen for half an hour in each of two languages',
      progress: languages >= 2 ? 1.0 : towards(secondLanguage, _bilingualSeconds),
    ),
  ];
}
