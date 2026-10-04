import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/book.dart';
import 'package:narrately/models/chapter.dart';
import 'package:narrately/models/playback_settings.dart';
import 'package:narrately/services/achievements.dart';
import 'package:narrately/services/listening_estimate.dart';
import 'package:narrately/services/listening_summary.dart';
import 'package:narrately/services/text_chunker.dart';

Chapter _chapter(int index, int words) {
  return Chapter(
    id: 'c$index',
    bookId: 'b',
    index: index,
    title: 'Chapter ${index + 1}',
    textContent: 'x' * 1000,
    wordCount: words,
  );
}

void main() {
  group('durations', () {
    test('turns words into time at the given pace and speed', () {
      expect(
        durationForWords(300, wordsPerMinute: 150, speed: 1.0),
        const Duration(minutes: 2),
      );
      expect(
        durationForWords(300, wordsPerMinute: 150, speed: 2.0),
        const Duration(minutes: 1),
      );
      expect(
        durationForWords(0, wordsPerMinute: 150, speed: 1.0),
        Duration.zero,
      );
      expect(
        durationForWords(300, wordsPerMinute: 0, speed: 1.0),
        Duration.zero,
      );
    });

    test('formats durations for reading', () {
      expect(formatDuration(const Duration(seconds: 20)), 'under a minute');
      expect(formatDuration(const Duration(minutes: 12)), '12 min');
      expect(formatDuration(const Duration(hours: 2)), '2 h');
      expect(formatDuration(const Duration(hours: 5, minutes: 20)), '5 h 20 min');
    });

    test('counts the words left in the chapter and the book', () {
      final chapters = [_chapter(0, 1000), _chapter(1, 2000), _chapter(2, 500)];
      final book = Book(
        id: 'b',
        title: 't',
        author: 'a',
        filePath: '/b.epub',
        chapters: chapters,
      );

      expect(remainingWordsInChapter(chapters[1], 250), 1500);
      expect(remainingWordsInChapter(chapters[1], 99999), 0);
      expect(remainingWordsInBook(book, chapters[1], 250), 2000);
      expect(remainingWordsInBook(book, chapters[0], 0), 3500);
      expect(totalWords(book), 3500);
    });

    test('estimates the days left at a daily pace', () {
      expect(daysToFinish(const Duration(hours: 2), 30 * 60), 4);
      expect(daysToFinish(const Duration(minutes: 31), 30 * 60), 2);
      expect(daysToFinish(Duration.zero, 30 * 60), 0);
      expect(daysToFinish(const Duration(hours: 2), 0), isNull);
    });
  });

  group('pace', () {
    test('prefers the pace measured for the language', () {
      const measured = {'ro': 130.0, 'en': 170.0};

      expect(wordsPerMinuteFor(measured, 'ro'), 130);
      expect(wordsPerMinuteFor(measured, 'en'), 170);
    });

    test('falls back to the average, then to the default', () {
      expect(wordsPerMinuteFor(const {'ro': 130.0, 'en': 170.0}, 'fr'), 150);
      expect(wordsPerMinuteFor(const {}, 'ro'), defaultWordsPerMinute);
      expect(wordsPerMinuteFor(const {'und': 140.0}, null), 140);
    });

    test('moves a little towards each new sample', () {
      final blended = blendPace(150, 200);

      expect(blended, greaterThan(150));
      expect(blended, lessThan(160));
    });
  });

  group('stepping back and forward', () {
    final chunks = [
      for (var i = 0; i < 10; i++)
        TextChunk('one two three four five six seven eight nine ten', i * 100),
    ];

    test('steps further back the longer the break', () {
      expect(autoRewindWords(const Duration(seconds: 10)), 0);
      expect(autoRewindWords(const Duration(minutes: 2)), 10);
      expect(autoRewindWords(const Duration(minutes: 30)), 25);
      expect(autoRewindWords(const Duration(hours: 5)), 50);
      expect(autoRewindWords(const Duration(days: 3)), 100);
    });

    test('rewinds by whole chunks and stops at the start', () {
      expect(rewindChunkIndex(chunks, 5, 0), 5);
      expect(rewindChunkIndex(chunks, 5, 10), 4);
      expect(rewindChunkIndex(chunks, 5, 25), 2);
      expect(rewindChunkIndex(chunks, 1, 500), 0);
    });

    test('goes forward by whole chunks and stops at the end', () {
      expect(forwardChunkIndex(chunks, 5, 10), 6);
      expect(forwardChunkIndex(chunks, 5, 25), 8);
      expect(forwardChunkIndex(chunks, 8, 500), 9);
    });

    test('startsNewParagraph looks at the gap between two chunks', () {
      const text = 'First sentence. Second sentence.\n\nA new paragraph.';
      final parts = chunkWithOffsets(text);

      expect(parts.map((c) => c.text), [
        'First sentence.',
        'Second sentence.',
        'A new paragraph.',
      ]);
      expect(startsNewParagraph(text, parts[0], parts[1]), isFalse);
      expect(startsNewParagraph(text, parts[1], parts[2]), isTrue);
    });

    test('a heading with no full stop is its own chunk', () {
      final parts = chunkWithOffsets('Chapter One\n\nIt was a dark night.');

      expect(parts.map((c) => c.text), ['Chapter One', 'It was a dark night.']);
      expect(parts[1].start, 13);
    });

    test('a single line break does not end a chunk', () {
      expect(
        chunkIntoSentences('Roses are red\nviolets are blue.'),
        ['Roses are red\nviolets are blue.'],
      );
    });
  });

  group('summarizeListening', () {
    // Wednesday 14 October 2026.
    final now = DateTime(2026, 10, 14, 21, 30);

    test('adds up this week from Monday and compares it with the last', () {
      final seconds = {
        '2026-10-12': 600, // Monday
        '2026-10-13': 1200,
        '2026-10-14': 300,
        '2026-10-11': 900, // Sunday, last week
        '2026-10-06': 900, // last week
      };
      final goals = {'2026-10-13': true, '2026-10-06': true};

      final summary = summarizeListening(seconds, goals, now);

      expect(summary.thisWeek.seconds, 2100);
      expect(summary.thisWeek.activeDays, 3);
      expect(summary.thisWeek.goalDays, 1);
      expect(summary.lastWeek.seconds, 1800);
      expect(summary.weekOverWeek, closeTo(1 / 6, 0.001));
    });

    test('adds up this month and the whole of the last', () {
      final seconds = {
        '2026-10-01': 100,
        '2026-10-14': 200,
        '2026-09-30': 400,
        '2026-09-01': 800,
        '2026-08-31': 1600,
      };

      final summary = summarizeListening(seconds, const {}, now);

      expect(summary.thisMonth.seconds, 300);
      expect(summary.lastMonth.seconds, 1200);
    });

    test('lists the last seven days oldest first, quiet days included', () {
      final summary = summarizeListening(
        {'2026-10-14': 700, '2026-10-08': 700},
        const {},
        now,
      );

      expect(summary.lastSevenDays, hasLength(7));
      expect(summary.lastSevenDays.first.date, DateTime(2026, 10, 8));
      expect(summary.lastSevenDays.last.date, DateTime(2026, 10, 14));
      expect(summary.averageDailySeconds, 200);
    });

    test('the recent pace starts at the first day anything was heard', () {
      // Listened on the 12th and the 14th: three days, not seven.
      final summary = summarizeListening(
        {'2026-10-12': 900, '2026-10-14': 900},
        const {},
        now,
      );

      expect(summary.recentDailySeconds, 600);
    });

    test('one day of listening is not a pace', () {
      expect(
        summarizeListening({'2026-10-14': 240}, const {}, now).recentDailySeconds,
        isNull,
      );
      expect(
        summarizeListening(const {}, const {}, now).recentDailySeconds,
        isNull,
      );
    });

    test('has nothing to compare when last week was empty', () {
      final summary = summarizeListening({'2026-10-14': 60}, const {}, now);

      expect(summary.weekOverWeek, isNull);
    });

    test('crosses a year boundary', () {
      final summary = summarizeListening(
        {'2025-12-31': 500, '2026-01-01': 100},
        const {},
        DateTime(2026, 1, 2),
      );

      expect(summary.thisMonth.seconds, 100);
      expect(summary.lastMonth.seconds, 500);
    });
  });

  group('achievementsFor', () {
    Achievement find(List<Achievement> all, String id) =>
        all.firstWhere((a) => a.id == id);

    test('nothing is unlocked on a fresh install', () {
      final all = achievementsFor(const AchievementInput());

      expect(all.where((a) => a.unlocked), isEmpty);
      expect(all.map((a) => a.id).toSet(), hasLength(all.length));
    });

    test('unlocks by streak, hours, books and library size', () {
      final all = achievementsFor(const AchievementInput(
        longestStreak: 8,
        totalSeconds: 11 * 3600,
        booksFinished: 1,
        booksInLibrary: 10,
      ));

      expect(find(all, 'streak_3').unlocked, isTrue);
      expect(find(all, 'streak_7').unlocked, isTrue);
      expect(find(all, 'streak_30').unlocked, isFalse);
      expect(find(all, 'streak_30').progress, closeTo(8 / 30, 0.001));
      expect(find(all, 'hours_10').unlocked, isTrue);
      expect(find(all, 'hours_50').unlocked, isFalse);
      expect(find(all, 'books_1').unlocked, isTrue);
      expect(find(all, 'books_5').progress, closeTo(0.2, 0.001));
      expect(find(all, 'library_10').unlocked, isTrue);
    });

    test('the bilingual badge needs real time in two languages', () {
      final one = achievementsFor(const AchievementInput(
        secondsByLanguage: {'ro': 7200, 'en': 900},
      ));
      expect(find(one, 'languages_2').unlocked, isFalse);
      expect(find(one, 'languages_2').progress, closeTo(0.5, 0.001));

      final both = achievementsFor(const AchievementInput(
        secondsByLanguage: {'ro': 7200, 'en': 1800},
      ));
      expect(find(both, 'languages_2').unlocked, isTrue);
    });
  });

  group('PlaybackSettings', () {
    test('defaults when nothing is stored', () {
      final settings = PlaybackSettings.fromMap(const {});

      expect(settings.skipWords, 50);
      expect(settings.autoRewind, isTrue);
      expect(settings.dialogueVoiceEnabled, isFalse);
      expect(settings.wordsPerMinute, isEmpty);
    });

    test('reads stored values and ignores malformed ones', () {
      final settings = PlaybackSettings.fromMap(const {
        'skip_words': '150',
        'paragraph_pause_ms': 'soon',
        'auto_rewind': '0',
        'dialogue_pitch': '1.12',
        'skip_footnotes': 'yes',
        'wpm.ro': '131.5',
        'wpm.en': 'fast',
      });

      expect(settings.skipWords, 150);
      expect(settings.paragraphPauseMs, 0);
      expect(settings.autoRewind, isFalse);
      expect(settings.dialogueVoiceEnabled, isTrue);
      expect(settings.skipFootnotes, isTrue);
      expect(settings.wordsPerMinute, {'ro': 131.5});
    });
  });
}
