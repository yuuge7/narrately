/// Something that happened to playback, kept so a listener who dozed off or
/// lost their place can see where they were and jump back.
enum PlaybackEventKind {
  play,
  pause,
  interrupted,
  unplugged,
  sleepOn,
  sleepEnded,
  shook,
  finished,
}

const Map<PlaybackEventKind, String> _eventKeys = {
  PlaybackEventKind.play: 'play',
  PlaybackEventKind.pause: 'pause',
  PlaybackEventKind.interrupted: 'interrupted',
  PlaybackEventKind.unplugged: 'unplugged',
  PlaybackEventKind.sleepOn: 'sleep_on',
  PlaybackEventKind.sleepEnded: 'sleep_end',
  PlaybackEventKind.shook: 'shook',
  PlaybackEventKind.finished: 'finished',
};

String playbackEventKey(PlaybackEventKind kind) => _eventKeys[kind]!;

/// Null for a kind written by a newer build; such rows are left out.
PlaybackEventKind? playbackEventFromKey(String? key) {
  for (final entry in _eventKeys.entries) {
    if (entry.value == key) return entry.key;
  }
  return null;
}

class PlaybackEvent {
  final int? id;
  final String bookId;
  final String chapterId;
  final int charOffset;
  final PlaybackEventKind kind;
  final DateTime createdAt;

  const PlaybackEvent({
    this.id,
    required this.bookId,
    required this.chapterId,
    required this.charOffset,
    required this.kind,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'book_id': bookId,
      'chapter_id': chapterId,
      'char_offset': charOffset,
      'kind': playbackEventKey(kind),
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  static PlaybackEvent? fromMap(Map<String, dynamic> map) {
    final kind = playbackEventFromKey(map['kind'] as String?);
    if (kind == null) return null;
    return PlaybackEvent(
      id: map['id'] as int?,
      bookId: (map['book_id'] as String?) ?? '',
      chapterId: (map['chapter_id'] as String?) ?? '',
      charOffset: (map['char_offset'] as int?) ?? 0,
      kind: kind,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as int?) ?? 0,
      ),
    );
  }
}
