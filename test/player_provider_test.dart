import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/book.dart';
import 'package:narrately/models/chapter.dart';
import 'package:narrately/models/user_stats.dart';
import 'package:narrately/providers/book_loader.dart';
import 'package:narrately/providers/database_provider.dart';
import 'package:narrately/providers/epub_providers.dart';
import 'package:narrately/providers/player_provider.dart';
import 'package:narrately/services/tts_service.dart';

import 'widget_test.dart' show MockDatabaseService;

/// An engine that finishes an utterance only when the test says so.
class FakeTts implements TtsService {
  final List<String> spoken = [];
  final List<Map<String, String>> voices = [
    {'name': 'english', 'locale': 'en-US'},
    {'name': 'romanian', 'locale': 'ro-RO'},
  ];
  String? voice;
  bool hangs = false;
  bool throwsOnVoice = false;
  VoidCallback? _onStart;
  VoidCallback? _onDone;
  void Function(dynamic)? _onError;

  void finish() => _onDone!();
  void fail(String message) => _onError!(message);

  @override
  void setStartHandler(VoidCallback handler) => _onStart = handler;
  @override
  void setCompletionHandler(VoidCallback handler) => _onDone = handler;
  @override
  void setErrorHandler(void Function(dynamic message) handler) =>
      _onError = handler;
  @override
  void setProgressHandler(
    void Function(String text, int start, int end, String word) handler,
  ) {}

  @override
  Future<void> speak(String text) async {
    if (hangs) return Completer<void>().future;
    spoken.add(text);
    _onStart!();
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> setSpeechRate(double rate) async {}
  @override
  Future<void> setPitch(double pitch) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<List<Map<String, String>>> getVoices() async => voices;

  @override
  Future<bool> setVoice(Map<String, String> next) async {
    if (throwsOnVoice) throw Exception('not bound to the engine');
    if (!voices.any((v) => v['name'] == next['name'])) return false;
    voice = next['name'];
    return true;
  }
}

class FakeDatabase extends MockDatabaseService {
  final List<Book> books;
  UserStats stats = const UserStats(lastListenedDate: '2020-01-01');
  final Map<String, Map<String, dynamic>> positions = {};
  int saves = 0;

  /// When set, saving a position waits for it.
  Completer<void>? holdSaves;

  FakeDatabase(this.books);

  @override
  Future<List<Book>> getAllBooks() async => books;
  @override
  Future<UserStats> getUserStats() async => stats;
  @override
  Future<UserStats> modifyUserStats(
    UserStats Function(UserStats current) change,
  ) async =>
      stats = change(stats);

  @override
  Future<void> savePlaybackState(
    String bookId,
    String chapterId,
    int chunkIndex,
    int charOffset,
  ) async {
    saves++;
    positions[bookId] = {
      'book_id': bookId,
      'last_chapter_id': chapterId,
      'last_position_words': chunkIndex,
      'last_position_chars': charOffset,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    await holdSaves?.future;
  }

  @override
  Future<Map<String, dynamic>?> getPlaybackState(String bookId) async =>
      positions[bookId];
}

Book book(String id, {String language = 'en', int chapters = 2}) {
  return Book(
    id: id,
    title: id,
    author: 'Author',
    filePath: '$id.epub',
    language: language,
    chapters: [
      for (var i = 0; i < chapters; i++)
        Chapter(
          id: '$id-$i',
          bookId: id,
          index: i,
          title: 'Chapter $i',
          textContent: 'First of $id $i. Second of $id $i.',
          wordCount: 8,
        ),
    ],
  );
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTts tts;
  late FakeDatabase db;
  late ProviderContainer container;
  final a = book('a');
  final b = book('b');
  final ro = book('ro', language: 'ro');

  Future<PlayerNotifier> start({UserStats? stats}) async {
    tts = FakeTts();
    db = FakeDatabase([a, b, ro]);
    if (stats != null) db.stats = stats;
    container = ProviderContainer(overrides: [
      databaseServiceProvider.overrideWithValue(db),
      ttsServiceProvider.overrideWithValue(tts),
    ]);
    addTearDown(container.dispose);
    container.listen(libraryProvider, (_, _) {});
    container.listen(playerProvider, (_, _) {});
    await settle();
    return container.read(playerProvider.notifier);
  }

  PlayerState state() => container.read(playerProvider);

  test('a pause while the finished chapter is being saved is kept', () async {
    final player = await start();
    await player.playChapter(a.chapters.first, startingCharOffset: 18);
    expect(tts.spoken, ['Second of a 0.']);

    db.holdSaves = Completer<void>();
    tts.finish();
    await settle();
    unawaited(player.pause());
    db.holdSaves!.complete();
    db.holdSaves = null;
    await settle();

    expect(state().isPlaying, isFalse);
    expect(state().currentChapter!.id, 'a-0');
    expect(tts.spoken, hasLength(1));
  });

  test('a pause while a book is opening keeps it from playing', () async {
    final player = await start();
    final opening = player.playChapter(a.chapters.first);
    await player.pause();
    await opening;

    expect(state().currentChapter!.id, 'a-0');
    expect(state().isPlaying, isFalse);
    expect(tts.spoken, isEmpty);
  });

  test('of two books opened at once the second one wins', () async {
    final player = await start();
    final first = player.playChapter(ro.chapters.first);
    final second = player.playChapter(a.chapters.first);
    await Future.wait([first, second]);
    await settle();

    expect(state().currentChapter!.id, 'a-0');
    expect(tts.spoken, ['First of a 0.']);
    expect(tts.voice, isNot('romanian'));
  });

  test('stopping a finished book does not move it off the end', () async {
    final player = await start();
    await player.playChapter(a.chapters.last, startingCharOffset: 18);
    tts.finish();
    await settle();
    expect(state().isPlaying, isFalse);
    final end = a.chapters.last.textContent.length;
    expect(db.positions['a']!['last_position_chars'], end);

    await player.pause();
    expect(db.positions['a']!['last_position_chars'], end);
  });

  test('a finished book starts over when played again', () async {
    final player = await start();
    await player.playChapter(a.chapters.last, startingCharOffset: 18);
    tts.finish();
    await settle();
    await player.resume();

    expect(state().currentChapter!.id, 'a-0');
    expect(tts.spoken.last, 'First of a 0.');
  });

  test('a book stopped at the end of a chapter goes on with the next',
      () async {
    final player = await start();
    await player.playChapter(a.chapters.first, startingCharOffset: 18);
    player.sleepAtChapterEnd();
    tts.finish();
    await settle();
    expect(state().isPlaying, isFalse);

    await player.resume();
    expect(state().currentChapter!.id, 'a-1');
  });

  test('opening a finished book leaves it finished', () async {
    await start();
    final end = a.chapters.last.textContent.length;
    await db.savePlaybackState('a', 'a-1', 1, end);
    final saves = db.saves;

    await loadBook(container.read, a, play: false);
    expect(state().currentChapter!.id, 'a-0');
    expect(db.saves, saves);
    expect(db.positions['a']!['last_position_chars'], end);
  });

  test('marking the loaded book finished survives a pause and a replay',
      () async {
    final player = await start();
    await player.playChapter(a.chapters.first);
    await player.finishBook();
    await player.pause();
    final end = a.chapters.last.textContent.length;
    expect(db.positions['a']!['last_chapter_id'], 'a-1');
    expect(db.positions['a']!['last_position_chars'], end);

    await player.resume();
    expect(state().currentChapter!.id, 'a-0');
  });

  test('an engine error stops playback and says why', () async {
    final player = await start();
    await player.playChapter(a.chapters.first);
    tts.fail('Error from TextToSpeech (speak) - -6');
    await settle();

    expect(state().isPlaying, isFalse);
    expect(state().errorMessage, contains('internet'));

    await player.resume();
    expect(state().errorMessage, isNull);
    expect(state().isPlaying, isTrue);
  });

  test('an engine that never answers does not play for ever', () async {
    // The wait is long, so the test ends it by hand.
    final waits = <void Function()>[];
    await runZoned(
      () async {
        final player = await start();
        tts.hangs = true;
        unawaited(player.playChapter(a.chapters.first));
        await settle();
        expect(state().isPlaying, isTrue);
        expect(state().errorMessage, isNull);

        waits.last();
        await settle();
        expect(state().isPlaying, isFalse);
        expect(state().errorMessage, isNotNull);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (duration == const Duration(seconds: 20)) waits.add(callback);
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
  });

  test('deleting the loaded book empties the player', () async {
    final player = await start();
    await player.playChapter(a.chapters.first);
    await player.closeBook('b');
    expect(state().isPlaying, isTrue);

    await player.closeBook('a');
    expect(state().isPlaying, isFalse);
    expect(state().currentChapter, isNull);
  });

  test('"Back to" is not offered across books', () async {
    final player = await start();
    await player.playChapter(a.chapters.first);
    await player.jumpTo(b.chapters.first, 0);
    expect(state().jumpBack, isNull);

    await player.jumpTo(b.chapters.last, 0);
    expect(state().jumpBack, isNotNull);
  });

  test('a voice picked for a book is still there after a pause', () async {
    final player = await start();
    await player.playChapter(a.chapters.first);
    await player.setVoice(tts.voices.last);
    await player.pause();
    await player.resume();
    expect(tts.voice, 'romanian');

    await player.playChapter(b.chapters.first);
    expect(tts.voice, 'english');
  });

  test('a saved voice the phone does not have is not assumed', () async {
    final player = await start(
      stats: const UserStats(
        lastListenedDate: '2020-01-01',
        preferredVoiceName: 'gone',
        preferredVoiceLocale: 'ro-RO',
      ),
    );
    await player.playChapter(ro.chapters.first);
    expect(tts.voice, 'romanian');
  });

  test('a voice the engine failed to switch to is asked for again', () async {
    final player = await start();
    tts.throwsOnVoice = true;
    await player.playChapter(ro.chapters.first);
    expect(state().voiceLocale, isNot('ro-RO'));

    expect(await player.setVoice(tts.voices.last), isFalse);
    expect(state().errorMessage, isNotNull);

    tts.throwsOnVoice = false;
    await player.playChapter(ro.chapters.last);
    expect(tts.voice, 'romanian');
  });

  test('speech errors are told apart', () {
    expect(speechErrorMessage('x (speak) - -9'), contains('downloaded'));
    expect(speechErrorMessage('x (speak) - -3'), contains('Try another'));
    expect(speechErrorMessage(null), contains('Try another'));
  });

  test('one malformed voice does not hide the others', () {
    expect(
      voicesFromEngine([
        {'name': null, 'locale': 'en'},
        <Object?, Object?>{'name': 'ok', 'locale': 'en', 'quality': 'high'},
        'junk',
      ]),
      [
        {'name': 'ok', 'locale': 'en'},
      ],
    );
  });
}
