/// Everything that turns a word count into a length of time, and back.
///
/// The TTS engine reports no durations, so every figure here is an estimate
/// built from how many words are left and how fast the engine has actually
/// been reading them.
library;

import '../models/book.dart';
import '../models/chapter.dart';
import 'text_chunker.dart';

/// Narration pace at speed 1.0 before any has been measured.
const double defaultWordsPerMinute = 155;

/// Samples outside this band are a stalled engine or a clock glitch, not a
/// reading pace.
const double minPlausibleWordsPerMinute = 70;
const double maxPlausibleWordsPerMinute = 320;

/// The measured pace for [language], falling back to the pace measured for
/// any language and then to the default.
double wordsPerMinuteFor(Map<String, double> measured, String? language) {
  final own = measured[language ?? unknownLanguageKey];
  if (own != null) return own;
  if (measured.isEmpty) return defaultWordsPerMinute;

  var total = 0.0;
  for (final value in measured.values) {
    total += value;
  }
  return total / measured.length;
}

/// Key under which the pace of books with no known language is kept.
const String unknownLanguageKey = 'und';

/// Folds one more observation into a running pace. The weight is small
/// because single sentences vary a lot: a list of names reads far slower
/// than dialogue.
double blendPace(double current, double sample) {
  return current + (sample - current) * 0.08;
}

Duration durationForWords(
  int words, {
  required double wordsPerMinute,
  required double speed,
}) {
  final perMinute = wordsPerMinute * speed;
  if (perMinute <= 0 || words <= 0) return Duration.zero;
  return Duration(milliseconds: (words / perMinute * 60000).round());
}

/// Words from [charOffset] to the end of [chapter], assuming words are spread
/// evenly through it.
int remainingWordsInChapter(Chapter chapter, int charOffset) {
  final length = chapter.textContent.length;
  if (length == 0) return 0;
  final fraction = (charOffset / length).clamp(0.0, 1.0);
  return (chapter.wordCount * (1 - fraction)).round();
}

/// Words from the current position to the end of the book.
int remainingWordsInBook(Book book, Chapter chapter, int charOffset) {
  var words = remainingWordsInChapter(chapter, charOffset);
  for (final later in book.chapters) {
    if (later.index > chapter.index) words += later.wordCount;
  }
  return words;
}

int totalWords(Book book) {
  var words = 0;
  for (final chapter in book.chapters) {
    words += chapter.wordCount;
  }
  return words;
}

/// "5 h 20 min", "12 min", "under a minute".
String formatDuration(Duration duration) {
  final minutes = (duration.inSeconds / 60).round();
  if (minutes < 1) return 'under a minute';
  if (minutes < 60) return '$minutes min';

  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours h' : '$hours h $rest min';
}

/// Days needed to listen through [remaining] at [dailySeconds] a day, or null
/// when there is no pace to go on.
int? daysToFinish(Duration remaining, int dailySeconds) {
  if (dailySeconds <= 0) return null;
  if (remaining <= Duration.zero) return 0;
  return (remaining.inSeconds / dailySeconds).ceil();
}

/// How many words to step back when narration resumes after [away].
///
/// The longer the break, the more of the thread is lost. A pause to answer
/// the door needs nothing; coming back the next day needs a good paragraph.
int autoRewindWords(Duration away) {
  if (away < const Duration(seconds: 30)) return 0;
  if (away < const Duration(minutes: 5)) return 10;
  if (away < const Duration(hours: 1)) return 25;
  if (away < const Duration(hours: 24)) return 50;
  return 100;
}

int countWords(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;
  return trimmed.split(RegExp(r'\s+')).length;
}

/// The chunk reached by going back about [words] words from [index]. Always
/// lands on the start of a chunk, so narration resumes on a whole sentence.
int rewindChunkIndex(List<TextChunk> chunks, int index, int words) {
  var target = index;
  var skipped = 0;
  while (skipped < words && target > 0) {
    target--;
    skipped += countWords(chunks[target].text);
  }
  return target;
}

/// The chunk reached by going forward about [words] words from [index].
int forwardChunkIndex(List<TextChunk> chunks, int index, int words) {
  var target = index;
  var skipped = 0;
  while (skipped < words && target < chunks.length - 1) {
    skipped += countWords(chunks[target].text);
    target++;
  }
  return target;
}
