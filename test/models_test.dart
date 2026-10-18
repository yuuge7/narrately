import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/appearance.dart';
import 'package:narrately/models/bookmark.dart';
import 'package:narrately/models/playback_event.dart';
import 'package:narrately/models/playback_settings.dart';
import 'package:narrately/theme/app_theme.dart';

void main() {
  group('Bookmark', () {
    test('reads a row saved before kinds existed as a plain bookmark', () {
      final bookmark = Bookmark.fromMap({
        'id': 'b',
        'book_id': 'book',
        'chapter_id': 'c1',
        'chunk_index': 3,
        'char_offset': null,
        'note': 'A line',
        'created_at': '2026-10-01T10:00:00.000',
      });
      expect(bookmark.kind, BookmarkKind.bookmark);
      expect(bookmark.charOffset, isNull);
      expect(bookmark.createdAt, DateTime(2026, 10, 1, 10));
    });

    test('keeps a known kind and ignores an unknown one', () {
      expect(bookmarkKindFromKey('quote'), BookmarkKind.quote);
      expect(bookmarkKindFromKey('favorite'), BookmarkKind.favorite);
      expect(bookmarkKindFromKey('sticker'), BookmarkKind.bookmark);
    });

    test('kind keys survive a round trip', () {
      for (final kind in BookmarkKind.values) {
        expect(bookmarkKindFromKey(bookmarkKindKey(kind)), kind);
      }
    });
  });

  group('PlaybackEvent', () {
    test('survives a round trip through its row', () {
      final event = PlaybackEvent(
        bookId: 'book',
        chapterId: 'c2',
        charOffset: 420,
        kind: PlaybackEventKind.sleepEnded,
        createdAt: DateTime(2026, 10, 17, 22, 40),
      );
      final copy = PlaybackEvent.fromMap({...event.toMap(), 'id': 7})!;
      expect(copy.id, 7);
      expect(copy.kind, PlaybackEventKind.sleepEnded);
      expect(copy.charOffset, 420);
      expect(copy.createdAt, event.createdAt);
    });

    test('drops a kind written by a newer build', () {
      expect(
        PlaybackEvent.fromMap({
          'book_id': 'book',
          'chapter_id': 'c1',
          'char_offset': 0,
          'kind': 'teleported',
          'created_at': 0,
        }),
        isNull,
      );
    });
  });

  group('AppearanceSettings', () {
    test('defaults when nothing is stored', () {
      final settings = AppearanceSettings.fromMap(const {});
      expect(settings.palette, 'dusk');
      expect(settings.pureBlack, isFalse);
      expect(settings.coverColors, isTrue);
      expect(settings.libraryGrid, isFalse);
    });

    test('reads stored flags', () {
      final settings = AppearanceSettings.fromMap(const {
        AppearanceSettings.keyPalette: 'moss',
        AppearanceSettings.keyPureBlack: '1',
        AppearanceSettings.keyCoverColors: '0',
        AppearanceSettings.keyReadAlong: '1',
      });
      expect(settings.palette, 'moss');
      expect(settings.pureBlack, isTrue);
      expect(settings.coverColors, isFalse);
      expect(settings.readAlong, isTrue);
    });

    test('an unknown palette key falls back to the default scheme', () {
      expect(paletteFor('neon').key, appPalettes.first.key);
      expect(paletteFor('lagoon').name, 'Lagoon');
    });
  });

  test('shake to keep listening is on unless turned off', () {
    expect(PlaybackSettings.fromMap(const {}).shakeToReset, isTrue);
    expect(
      PlaybackSettings.fromMap(
        const {PlaybackSettings.keyShakeToReset: '0'},
      ).shakeToReset,
      isFalse,
    );
  });
}
