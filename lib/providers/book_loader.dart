import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../models/book.dart';
import '../models/chapter.dart';
import 'database_provider.dart';
import 'player_provider.dart';

/// Reads a provider. Both a widget's `ref.read` and a notifier's fit, so
/// the home screen widget can load a book the same way the screens do.
typedef ProviderRead = T Function<T>(ProviderListenable<T> provider);

/// Whether the player has a chapter of [book] loaded.
bool isLoadedInPlayer(ProviderRead read, Book book) =>
    read(playerProvider).currentChapter?.bookId == book.id;

/// Loads [book] at its saved position, unless the player already has it.
///
/// [play] starts narration; otherwise the book is only opened, so the
/// listener can look before pressing play.
Future<void> loadBook(ProviderRead read, Book book, {required bool play}) async {
  if (book.chapters.isEmpty) return;
  final notifier = read(playerProvider.notifier);

  if (isLoadedInPlayer(read, book)) {
    if (play && !read(playerProvider).isPlaying) await notifier.resume();
    return;
  }

  final saved = await read(databaseServiceProvider).getPlaybackState(book.id);

  Chapter chapter = book.chapters.first;
  var chunkIndex = 0;
  int? charOffset;
  int? savedAtMs;

  final lastChapterId = saved?['last_chapter_id'] as String?;
  for (final candidate in book.chapters) {
    if (candidate.id == lastChapterId) {
      chapter = candidate;
      chunkIndex = (saved?['last_position_words'] as int?) ?? 0;
      charOffset = saved?['last_position_chars'] as int?;
      savedAtMs = saved?['updated_at'] as int?;
      break;
    }
  }

  // A finished book starts again from the top rather than replaying its
  // last sentence and stopping.
  final atEnd = charOffset != null &&
      chapter.index == book.chapters.length - 1 &&
      charOffset >= chapter.textContent.length;
  if (atEnd) {
    chapter = book.chapters.first;
    chunkIndex = 0;
    charOffset = 0;
    savedAtMs = null;
  }

  await notifier.playChapter(
    chapter,
    startingChunkIndex: chunkIndex,
    startingCharOffset: charOffset,
    forceRestart: true,
    autoPlay: play,
    savedAtMs: savedAtMs,
  );
}
