/// What a bookmark is for. Shown as its icon and used to filter the list.
enum BookmarkKind { bookmark, note, favorite, quote }

const Map<BookmarkKind, String> _kindKeys = {
  BookmarkKind.bookmark: 'bookmark',
  BookmarkKind.note: 'note',
  BookmarkKind.favorite: 'favorite',
  BookmarkKind.quote: 'quote',
};

const Map<BookmarkKind, String> _kindLabels = {
  BookmarkKind.bookmark: 'Bookmarks',
  BookmarkKind.note: 'Notes',
  BookmarkKind.favorite: 'Favorites',
  BookmarkKind.quote: 'Quotes',
};

String bookmarkKindKey(BookmarkKind kind) => _kindKeys[kind]!;

/// Plural, for the filter chips.
String bookmarkKindLabel(BookmarkKind kind) => _kindLabels[kind]!;

/// Rows written before kinds existed have no value, and a newer build may
/// have written one this build does not know; both read as a plain bookmark.
BookmarkKind bookmarkKindFromKey(String? key) {
  for (final entry in _kindKeys.entries) {
    if (entry.value == key) return entry.key;
  }
  return BookmarkKind.bookmark;
}

class Bookmark {
  final String id;
  final String bookId;
  final String chapterId;
  final int chunkIndex;

  /// Character offset into the chapter text. Null for rows saved before the
  /// column existed, which only know their chunk index.
  final int? charOffset;

  /// The user's title for it. For a quote, the sentence that was being read.
  final String note;
  final BookmarkKind kind;
  final DateTime createdAt;

  const Bookmark({
    required this.id,
    required this.bookId,
    required this.chapterId,
    required this.chunkIndex,
    required this.charOffset,
    required this.note,
    required this.kind,
    required this.createdAt,
  });

  factory Bookmark.fromMap(Map<String, dynamic> map) {
    return Bookmark(
      id: map['id'] as String,
      bookId: (map['book_id'] as String?) ?? '',
      chapterId: (map['chapter_id'] as String?) ?? '',
      chunkIndex: (map['chunk_index'] as int?) ?? 0,
      charOffset: map['char_offset'] as int?,
      note: (map['note'] as String?) ?? '',
      kind: bookmarkKindFromKey(map['kind'] as String?),
      createdAt: DateTime.tryParse((map['created_at'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
