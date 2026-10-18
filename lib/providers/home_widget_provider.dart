import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../services/listening_estimate.dart';
import '../services/platform_bridge.dart';
import '../services/reading_progress.dart';
import '../services/voice_matcher.dart';
import 'book_loader.dart';
import 'epub_providers.dart';
import 'library_progress_provider.dart';
import 'player_provider.dart';
import 'settings_provider.dart';
import 'stats_provider.dart';

/// Keeps the home screen widget in step with playback, and carries out its
/// play, rewind and fast-forward buttons.
///
/// Created once at startup and kept for the life of the app. The Flutter
/// engine outlives the activity, so this goes on working with the app in the
/// background, which is when the widget is used.
class HomeWidgetNotifier extends Notifier<void> {
  final PlatformBridge _bridge = const PlatformBridge();

  /// The progress bar moves every sentence; the widget is redrawn for it at
  /// most this often. Play, pause and a new chapter redraw at once.
  static const Duration _progressInterval = Duration(seconds: 15);

  DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _pending;

  @override
  void build() {
    ref.listen(playerProvider, (previous, next) {
      final changed = previous?.isPlaying != next.isPlaying ||
          previous?.currentChapter?.id != next.currentChapter?.id ||
          previous?.sleepTimerEndTime != next.sleepTimerEndTime ||
          previous?.stopAtChapterEnd != next.stopAtChapterEnd;
      _schedule(now: changed);
    });
    ref.listen(libraryProvider.select((s) => s.books), (_, _) => _schedule(now: true));
    ref.listen(libraryProgressProvider, (_, _) => _schedule(now: true));
    ref.onDispose(() => _pending?.cancel());

    unawaited(_start());
  }

  Future<void> _start() async {
    final pending = await _bridge.listenForWidgetActions(_onAction);
    if (pending != null) await _onAction(pending);
    _schedule(now: true);
  }

  void _schedule({required bool now}) {
    final since = DateTime.now().difference(_lastPush);
    if (now || since >= _progressInterval) {
      _pending?.cancel();
      _pending = null;
      unawaited(_push());
      return;
    }
    _pending ??= Timer(_progressInterval - since, () {
      _pending = null;
      unawaited(_push());
    });
  }

  Future<void> _push() async {
    _lastPush = DateTime.now();
    await _bridge.updateWidget(_snapshot());
  }

  /// The book the widget should show: the one in the player, or else the
  /// one listened to most recently.
  (Book, BookProgress)? _latestBook() {
    final books = ref.read(libraryProvider).books;
    final progress = ref.read(libraryProgressProvider).value ?? const {};
    Book? latest;
    var latestAt = 0;
    for (final book in books) {
      final p = progress[book.id];
      if (p == null || !p.started || p.finished) continue;
      if (p.updatedAt > latestAt) {
        latestAt = p.updatedAt;
        latest = book;
      }
    }
    return latest == null ? null : (latest, progress[latest.id]!);
  }

  Map<String, Object?> _snapshot() {
    final player = ref.read(playerProvider);
    final chapter = player.currentChapter;

    Book? book;
    if (chapter != null) {
      for (final candidate in ref.read(libraryProvider).books) {
        if (candidate.id == chapter.bookId) book = candidate;
      }
    }

    if (book != null && chapter != null) {
      final chunks = player.currentChunks;
      final offset = chunks.isEmpty
          ? 0
          : chunks[player.currentChunkIndex.clamp(0, chunks.length - 1)].start;
      final left = durationForWords(
        remainingWordsInBook(book, chapter, offset),
        wordsPerMinute: ref.read(playerProvider.notifier).wordsPerMinute,
        speed: player.playbackSpeed,
      );
      return _values(
        book,
        chapterLabel: 'Ch. ${chapter.index + 1} of ${book.chapters.length}',
        fraction: fractionOfBook(book, chapter.id, offset),
        left: left,
        playing: player.isPlaying,
        sleepEndsAt: player.sleepTimerEndTime,
        sleepAtChapterEnd: player.stopAtChapterEnd,
      );
    }

    final latest = _latestBook();
    if (latest == null) return const {'hasBook': false};
    final (recent, progress) = latest;
    final pace = wordsPerMinuteFor(
          ref.read(settingsProvider).wordsPerMinute,
          primaryLanguageCode(recent.language),
        ) *
        (recent.playbackSpeed ??
            ref.read(statsProvider).stats?.preferredSpeed ??
            1.0);
    return _values(
      recent,
      chapterLabel: '${(progress.fraction * 100).floor()}% of book',
      fraction: progress.fraction,
      left: durationForWords(
        (totalWords(recent) * (1 - progress.fraction)).round(),
        wordsPerMinute: pace,
        speed: 1,
      ),
      playing: false,
      sleepEndsAt: null,
      sleepAtChapterEnd: false,
    );
  }

  static Map<String, Object?> _values(
    Book book, {
    required String chapterLabel,
    required double fraction,
    required Duration left,
    required bool playing,
    required DateTime? sleepEndsAt,
    required bool sleepAtChapterEnd,
  }) {
    return {
      'hasBook': true,
      'title': book.title,
      'author': book.author,
      'chapter': chapterLabel,
      'timeLeft': '${formatDuration(left)} left',
      'progress': (fraction.clamp(0.0, 1.0) * 1000).round(),
      'playing': playing,
      'coverPath': book.coverImagePath,
      'sleepEndsAt': sleepEndsAt?.millisecondsSinceEpoch ?? 0,
      'sleepAtChapterEnd': sleepAtChapterEnd,
    };
  }

  Future<void> _onAction(String action) async {
    final notifier = ref.read(playerProvider.notifier);
    final loaded = ref.read(playerProvider).currentChapter != null;

    switch (action) {
      case 'toggle':
        if (loaded) {
          if (ref.read(playerProvider).isPlaying) {
            await notifier.pause();
          } else {
            await notifier.resume();
          }
          return;
        }
        final book = await _bookToResume();
        if (book != null) await loadBook(ref.read, book, play: true);
      case 'rewind':
        if (loaded) await notifier.rewind();
      case 'forward':
        if (loaded) await notifier.fastForward();
    }
  }

  /// The most recent book, once the library has loaded. A press that opened
  /// the app arrives while the library is still being read from disk.
  Future<Book?> _bookToResume() async {
    for (var i = 0; i < 50 && ref.read(libraryProvider).isLoading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await ref.read(libraryProgressProvider.future);
    return _latestBook()?.$1;
  }
}

final homeWidgetProvider = NotifierProvider<HomeWidgetNotifier, void>(() {
  return HomeWidgetNotifier();
});
