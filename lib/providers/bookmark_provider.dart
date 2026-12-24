import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/bookmark.dart';
import '../models/playback_event.dart';
import 'database_provider.dart';

final bookmarksProvider =
    FutureProvider.family<List<Bookmark>, String>((ref, bookId) async {
  final db = ref.read(databaseServiceProvider);
  final rows = await db.getBookmarks(bookId);
  return [for (final row in rows) Bookmark.fromMap(row)];
});

/// The book's listening history, newest first. Invalidated by the player
/// each time it records an event.
final playbackEventsProvider =
    FutureProvider.family<List<PlaybackEvent>, String>((ref, bookId) {
  return ref.read(databaseServiceProvider).getPlaybackEvents(bookId);
});

class BookmarkNotifier extends Notifier<void> {
  @override
  void build() {}

  Future<void> addBookmark(
    String bookId,
    String chapterId,
    int chunkIndex,
    int charOffset,
    String note, {
    BookmarkKind kind = BookmarkKind.bookmark,
    DateTime? createdAt,
  }) async {
    final db = ref.read(databaseServiceProvider);
    final id = const Uuid().v4();
    await db.addBookmark(
      id,
      bookId,
      chapterId,
      chunkIndex,
      charOffset,
      note,
      kind: bookmarkKindKey(kind),
      createdAt: createdAt,
    );
    ref.invalidate(bookmarksProvider(bookId));
  }

  Future<void> updateBookmark(
    Bookmark bookmark, {
    required String note,
    required BookmarkKind kind,
  }) async {
    await ref
        .read(databaseServiceProvider)
        .updateBookmark(bookmark.id, note, bookmarkKindKey(kind));
    ref.invalidate(bookmarksProvider(bookmark.bookId));
  }

  Future<void> deleteBookmark(String bookId, String bookmarkId) async {
    final db = ref.read(databaseServiceProvider);
    await db.deleteBookmark(bookmarkId);
    ref.invalidate(bookmarksProvider(bookId));
  }
}

final bookmarkNotifierProvider = NotifierProvider<BookmarkNotifier, void>(() {
  return BookmarkNotifier();
});
