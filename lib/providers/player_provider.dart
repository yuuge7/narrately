import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import '../models/book.dart';
import '../models/chapter.dart';
import '../models/playback_event.dart';
import '../models/playback_settings.dart';
import '../services/tts_service.dart';
import '../services/text_chunker.dart';
import '../services/voice_matcher.dart';
import '../services/audio_handler.dart';
import '../services/book_parse_exception.dart';
import '../services/dialogue_detector.dart';
import '../services/language_detector.dart';
import '../services/listening_estimate.dart';
import '../services/listening_summary.dart';
import '../services/platform_bridge.dart';
import '../services/speech_text.dart';
import 'bookmark_provider.dart';
import 'database_provider.dart';
import 'epub_providers.dart';
import 'library_progress_provider.dart';
import 'listening_totals_provider.dart';
import 'pronunciation_provider.dart';
import 'settings_provider.dart';
import 'stats_provider.dart';
import 'recent_playback_provider.dart';

final ttsServiceProvider = Provider<TtsService>((ref) {
  return TtsService();
});

/// The word the engine is speaking right now.
///
/// This lives apart from [PlayerState] on purpose: it changes several times a
/// second, and putting it in the player state rebuilt the whole chunk list —
/// and with it the scroll machinery — on every word.
class SpokenWord {
  final int chunkIndex;
  final int start;
  final int end;

  const SpokenWord({
    required this.chunkIndex,
    required this.start,
    required this.end,
  });
}

class SpokenWordNotifier extends Notifier<SpokenWord?> {
  @override
  SpokenWord? build() => null;

  void show(SpokenWord word) => state = word;

  void clear() {
    if (state != null) state = null;
  }
}

final spokenWordProvider = NotifierProvider<SpokenWordNotifier, SpokenWord?>(() {
  return SpokenWordNotifier();
});

/// Where the listener was before a seek or a jump, so it can be undone.
class JumpBack {
  final String chapterId;
  final int chapterIndex;
  final int charOffset;

  /// Estimated time into that chapter, for the "Back to 6:43" label.
  final Duration position;

  const JumpBack({
    required this.chapterId,
    required this.chapterIndex,
    required this.charOffset,
    required this.position,
  });
}

class PlayerState {
  final Chapter? currentChapter;
  final bool isPlaying;
  final double playbackSpeed;
  final double playbackPitch;
  final String? voiceName;
  final String? voiceLocale;
  final List<TextChunk> currentChunks;
  final int currentChunkIndex;
  final DateTime? sleepTimerEndTime;

  /// Stop when the current chapter ends instead of rolling into the next one.
  final bool stopAtChapterEnd;

  /// Set for a short while after a seek or a jump; see [JumpBack].
  final JumpBack? jumpBack;

  /// Why narration stopped on its own, in words for the listener. Cleared the
  /// next time something is played.
  final String? errorMessage;

  const PlayerState({
    this.currentChapter,
    this.isPlaying = false,
    this.playbackSpeed = 1.0,
    this.playbackPitch = 1.0,
    this.voiceName,
    this.voiceLocale,
    this.currentChunks = const [],
    this.currentChunkIndex = 0,
    this.sleepTimerEndTime,
    this.stopAtChapterEnd = false,
    this.jumpBack,
    this.errorMessage,
  });

  PlayerState copyWith({
    Chapter? currentChapter,
    bool? isPlaying,
    double? playbackSpeed,
    double? playbackPitch,
    String? voiceName,
    String? voiceLocale,
    List<TextChunk>? currentChunks,
    int? currentChunkIndex,
    DateTime? sleepTimerEndTime,
    bool? stopAtChapterEnd,
    JumpBack? jumpBack,
    bool clearJumpBack = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PlayerState(
      currentChapter: currentChapter ?? this.currentChapter,
      isPlaying: isPlaying ?? this.isPlaying,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      playbackPitch: playbackPitch ?? this.playbackPitch,
      voiceName: voiceName ?? this.voiceName,
      voiceLocale: voiceLocale ?? this.voiceLocale,
      currentChunks: currentChunks ?? this.currentChunks,
      currentChunkIndex: currentChunkIndex ?? this.currentChunkIndex,
      sleepTimerEndTime: sleepTimerEndTime ?? this.sleepTimerEndTime,
      stopAtChapterEnd: stopAtChapterEnd ?? this.stopAtChapterEnd,
      jumpBack: clearJumpBack ? null : (jumpBack ?? this.jumpBack),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  /// Sets the voice, or clears it, which copyWith cannot do.
  PlayerState withVoice(String? name, String? locale) {
    return PlayerState(
      currentChapter: currentChapter,
      isPlaying: isPlaying,
      playbackSpeed: playbackSpeed,
      playbackPitch: playbackPitch,
      voiceName: name,
      voiceLocale: locale,
      currentChunks: currentChunks,
      currentChunkIndex: currentChunkIndex,
      sleepTimerEndTime: sleepTimerEndTime,
      stopAtChapterEnd: stopAtChapterEnd,
      jumpBack: jumpBack,
      errorMessage: errorMessage,
    );
  }

  /// copyWith cannot set a nullable field back to null, so clearing the sleep
  /// timer needs its own constructor call.
  PlayerState withoutSleepTimer() {
    return PlayerState(
      currentChapter: currentChapter,
      isPlaying: isPlaying,
      playbackSpeed: playbackSpeed,
      playbackPitch: playbackPitch,
      voiceName: voiceName,
      voiceLocale: voiceLocale,
      currentChunks: currentChunks,
      currentChunkIndex: currentChunkIndex,
      sleepTimerEndTime: null,
      stopAtChapterEnd: false,
      jumpBack: jumpBack,
      errorMessage: errorMessage,
    );
  }

  /// True while any kind of sleep timer is armed.
  bool get hasSleepTimer => sleepTimerEndTime != null || stopAtChapterEnd;
}

class PlayerNotifier extends Notifier<PlayerState> {
  static const int _flushIntervalSeconds = 5;

  /// How long before a timed sleep timer runs out the volume starts to drop.
  /// Longer than a minute because the volume can only change between
  /// sentences, and a long one would otherwise swallow the whole fade.
  static const Duration _fadeWindow = Duration(seconds: 90);

  late TtsService _ttsService;
  bool _disposed = false;

  /// Calls to the engine's stop() still in flight. While there are any, a
  /// completion callback belongs to an utterance that was cut off, not to one
  /// that finished. A counter rather than a flag, because two seeks in quick
  /// succession overlap and the first to return must not clear the guard for
  /// the second.
  int _flushes = 0;

  /// Bumped every time the thing being narrated changes. Anything that has
  /// waited — for the engine to stop, for a paragraph pause — compares the
  /// value it started with against this before it speaks.
  int _utterance = 0;

  /// Bumped by every [playChapter] and every [pause]. Opening a chapter has
  /// to wait for settings and voices, and what the listener does meanwhile
  /// must win: a second book opened replaces the first, and a pause keeps the
  /// chapter from starting to play.
  int _openings = 0;
  int _pauses = 0;

  /// Bumped whenever a voice is asked for, so a slow voice lookup for one
  /// book does not land on the next.
  int _voiceRequests = 0;

  /// True once the loaded chapter has been read to its last word and
  /// narration stopped there. Playing from here goes on to the next chapter,
  /// or back to the start of a finished book, instead of repeating the last
  /// sentence.
  bool _atChapterEnd = false;

  /// Fires when the engine was given text and never began to speak. Without
  /// a speech engine on the phone there is no error callback at all: the
  /// call never returns.
  Timer? _startWatch;
  static const Duration _startTimeout = Duration(seconds: 20);

  /// True from the moment an utterance is handed to the engine until its
  /// completion is handled, so a stray callback during a pause is ignored.
  bool _awaitingCompletion = false;

  /// The utterances that make up the chunk being read, and which one is
  /// playing. More than one only when dialogue is voiced separately.
  List<SpeechSegment> _segments = const [];
  int _segmentIndex = 0;

  /// What the engine was last set to, so a pitch or volume that has not
  /// changed does not cost a platform call per sentence.
  double? _enginePitch;
  double? _engineVolume;

  /// When narration last stopped, for stepping back on resume.
  DateTime? _pausedAt;

  /// Times one chunk from first word to last, to measure the engine's pace.
  final Stopwatch _chunkClock = Stopwatch();
  int _clockedUtterance = -1;

  /// Pace measured this session, per language, and which of those figures
  /// have yet to be written to the settings table.
  final Map<String, double> _pace = {};
  final Set<String> _unsavedPace = {};

  /// Derived from the chapter text and reused for every chunk in it.
  String? _contextChapterId;
  Set<String> _repeatedLines = const {};
  List<DialogueRange>? _dialogue;

  /// Language worked out from the text of books that declare none, by book
  /// id. A null entry means detection ran and could not tell.
  final Map<String, String?> _detectedLanguage = {};
  Timer? _listenTimer;
  int _unflushedSeconds = 0;
  Timer? _sleepTimer;
  Timer? _jumpBackTimer;

  /// Length of the timed sleep timer last set, which a shake starts over.
  int _sleepMinutes = 0;

  /// When a timed sleep timer last stopped the narration. A shake shortly
  /// after brings it back, for the listener who was not quite asleep.
  DateTime? _sleepEndedAt;
  StreamSubscription<void>? _shakeSub;
  Timer? _shakeGraceTimer;
  static const Duration _shakeGrace = Duration(minutes: 2);
  final PlatformBridge _bridge = const PlatformBridge();

  /// How long the "Back to" chip stays offered after a jump.
  static const Duration _jumpBackWindow = Duration(seconds: 30);

  AudioSession? _audioSession;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _noisySub;
  bool _pausedByInterruption = false;

  /// Voice chosen for each language during this session, keyed by primary
  /// subtag. Seeded from the saved preference and updated whenever the user
  /// picks a voice by hand, so an automatic switch never discards their choice.
  final Map<String, Map<String, String>> _voiceByLanguage = {};

  /// Voice picked by hand while a book was open, by book id. It wins over the
  /// book's language: a voice chosen for a book must still be reading it
  /// after a pause.
  final Map<String, Map<String, String>> _voiceByBook = {};

  /// The voice saved in user_stats, used for books whose language is unknown.
  Map<String, String>? _preferredVoice;

  /// The speed saved in user_stats, used for books with no override of their
  /// own and as the starting point for the next book.
  double _defaultSpeed = 1.0;

  @override
  PlayerState build() {
    _ttsService = ref.watch(ttsServiceProvider);
    _disposed = false;
    _forgetSession();

    _ttsService.setStartHandler(_stopStartWatch);
    _ttsService.setCompletionHandler(() {
      _onUtteranceFinished();
    });

    // Only a real synthesis error means playback stopped. The cancel callback
    // also fires every time a new utterance flushes the previous one, so using
    // it here left isPlaying false while the engine kept reading aloud.
    _ttsService.setErrorHandler((Object? message) {
      if (_flushes > 0 || !_awaitingCompletion) return;
      unawaited(_onSpeechFailed(message));
    });

    _ttsService.setProgressHandler((text, start, end, word) {
      if (_disposed || !state.isPlaying) return;
      _stopStartWatch();
      if (_segmentIndex >= _segments.length) return;

      // The engine counts in the text it was given, which is not always the
      // text on screen: see speech_text.dart.
      final (shownStart, shownEnd) =
          _segments[_segmentIndex].toChunkRange(start, end);
      ref.read(spokenWordProvider.notifier).show(SpokenWord(
            chunkIndex: state.currentChunkIndex,
            start: shownStart,
            end: shownEnd,
          ));
    });

    audioHandler?.onPlay = resume;
    audioHandler?.onPause = pause;
    audioHandler?.onStop = pause;
    audioHandler?.onFastForward = fastForward;
    audioHandler?.onRewind = rewind;
    audioHandler?.onSkipToNext = skipToNextChapter;
    audioHandler?.onSkipToPrevious = skipToPreviousChapter;
    audioHandler?.onSeek = seekToPosition;

    ref.onDispose(() {
      _disposed = true;
      _listenTimer?.cancel();
      _listenTimer = null;
      _stopStartWatch();
      _cancelSleepTimer();
      _stopWatchingShakes();
      _jumpBackTimer?.cancel();
      _interruptionSub?.cancel();
      _noisySub?.cancel();
    });

    // If the saved settings cannot be read, narration still has to work: it
    // carries on with the defaults rather than waiting on a failed future.
    _initialSettings = _loadInitialSettings().catchError((Object _) {});
    _listenForAudioInterruptions();

    return const PlayerState();
  }

  /// Drops what was learnt from the database and the engine. The notifier
  /// object outlives a rebuild, and after a backup is restored all of it
  /// belongs to the library that was replaced.
  void _forgetSession() {
    ++_utterance;
    _awaitingCompletion = false;
    _atChapterEnd = false;
    _segments = const [];
    _segmentIndex = 0;
    _enginePitch = null;
    _engineVolume = null;
    _pausedAt = null;
    _pace.clear();
    _unsavedPace.clear();
    _contextChapterId = null;
    _detectedLanguage.clear();
    _unflushedSeconds = 0;
    _sleepEndedAt = null;
    _pausedByInterruption = false;
    _voiceByLanguage.clear();
    _voiceByBook.clear();
    _preferredVoice = null;
    _defaultSpeed = 1.0;
  }

  /// Completes once the saved speed, pitch and voice have been applied.
  ///
  /// Playback waits on this. The notifier is first created by whatever asks
  /// it to play, so without the wait the two ran side by side: the book's own
  /// voice was chosen first and the saved one applied on top of it a moment
  /// later, which is how the first Romanian book opened after a launch came
  /// to be read by the English voice.
  late Future<void> _initialSettings;

  Future<void> _loadInitialSettings() async {
    final db = ref.read(databaseServiceProvider);
    final stats = await db.getUserStats();
    if (_disposed) return;

    _defaultSpeed = stats.preferredSpeed;

    state = state.copyWith(
      playbackSpeed: stats.preferredSpeed,
      playbackPitch: stats.preferredPitch,
    );

    await _ttsService.setSpeechRate(stats.preferredSpeed);
    await _ttsService.setPitch(stats.preferredPitch);
    _enginePitch = stats.preferredPitch;
    if (stats.preferredVoiceName != null && stats.preferredVoiceLocale != null) {
      final saved = {
        'name': stats.preferredVoiceName!,
        'locale': stats.preferredVoiceLocale!,
      };
      // Claiming a voice the engine does not have would make every book in
      // its language look matched already, and be read by whatever voice the
      // engine fell back to.
      if (!await _ttsService.setVoice(saved) || _disposed) return;
      state = state.copyWith(
        voiceName: saved['name'],
        voiceLocale: saved['locale'],
      );
      _preferredVoice = saved;

      final code = primaryLanguageCode(stats.preferredVoiceLocale);
      if (code != null) _voiceByLanguage[code] = saved;
    }
  }

  // ---------------------------------------------------------------- audio focus

  /// Reacts to another app taking the audio: a call, a navigation prompt, a
  /// music player. Without this the narration carried on underneath.
  Future<void> _listenForAudioInterruptions() async {
    try {
      final session = await AudioSession.instance;
      if (_disposed) return;

      _audioSession = session;
      _interruptionSub =
          session.interruptionEventStream.listen(_onInterruption);
      _noisySub = session.becomingNoisyEventStream.listen((_) {
        // Headphones pulled out. Continuing would play the book out loud.
        if (state.isPlaying) pause(reason: PlaybackEventKind.unplugged);
      });
    } catch (e) {
      // Audio focus is a courtesy; playback must still work without it.
    }
  }

  void _onInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      // The session is configured with androidWillPauseWhenDucked, so a duck
      // request arrives as a pause and speech is never left half-audible.
      if (event.type == AudioInterruptionType.duck) return;
      if (!state.isPlaying) return;
      _pausedByInterruption = true;
      // Keep the focus request alive. Abandoning it here unregisters the
      // listener that reports the focus coming back, so the call would end
      // and the book would stay silent.
      pause(releaseFocus: false, reason: PlaybackEventKind.interrupted);
      return;
    }

    if (!_pausedByInterruption) return;
    _pausedByInterruption = false;

    // Only a transient interruption hands the audio back. After a permanent
    // one another app is playing, and resuming would talk over it.
    if (event.type == AudioInterruptionType.pause) resume();
  }

  Future<void> _setSessionActive(bool active) async {
    try {
      await _audioSession?.setActive(active);
    } catch (e) {
      // Ignored for the same reason as above.
    }
  }

  // ------------------------------------------------------------------- timers

  void _startTimer() {
    _stopTimer();
    _listenTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!state.isPlaying) return;
      _unflushedSeconds++;
      if (_unflushedSeconds >= _flushIntervalSeconds) {
        _flushListenTime();
      }
    });
  }

  void _stopTimer() {
    _listenTimer?.cancel();
    _listenTimer = null;
    _flushListenTime();
  }

  /// Listening time is written in [_flushIntervalSeconds] batches; a write per
  /// tick meant two DB round trips every second for the whole playback session.
  void _flushListenTime() {
    if (_unflushedSeconds <= 0) return;
    final seconds = _unflushedSeconds;
    _unflushedSeconds = 0;
    if (_disposed) return;
    unawaited(_recordListenTime(seconds));

    final chapter = state.currentChapter;
    if (chapter != null) unawaited(_recordBookListening(chapter, seconds));
  }

  /// Like the history, the totals are best-effort: losing five seconds of
  /// them must not interrupt playback.
  Future<void> _recordListenTime(int seconds) async {
    try {
      await ref.read(statsProvider.notifier).addListenTime(seconds);
    } catch (e) {
      debugPrint('Could not record listening time: $e');
    }
  }

  /// The same seconds again, filed under the book they were spent on.
  Future<void> _recordBookListening(Chapter chapter, int seconds) async {
    try {
      await ref.read(databaseServiceProvider).addBookListenTime(
            chapter.bookId,
            dayKey(DateTime.now()),
            seconds,
            _languageCodeFor(chapter),
          );
    } catch (e) {
      debugPrint('Could not record listening time: $e');
      return;
    }
    if (_disposed) return;
    ref.invalidate(bookListenTotalsProvider);
    ref.invalidate(languageListenTotalsProvider);
  }

  void setSleepTimer(int minutes) {
    _cancelSleepTimer();
    if (minutes > 0) {
      final endTime = DateTime.now().add(Duration(minutes: minutes));
      state = state.copyWith(
        sleepTimerEndTime: endTime,
        stopAtChapterEnd: false,
      );
      _sleepMinutes = minutes;
      _sleepEndedAt = null;
      _armSleepTimer(endTime);
      _watchShakes();
      _recordEvent(PlaybackEventKind.sleepOn);
    } else {
      state = state.withoutSleepTimer();
      _stopWatchingShakes();
    }
  }

  void _armSleepTimer(DateTime endTime) {
    _cancelSleepTimer();
    final left = endTime.difference(DateTime.now());
    _sleepTimer = Timer(left.isNegative ? Duration.zero : left, () {
      final wasPlaying = state.isPlaying;
      unawaited(pause(reason: PlaybackEventKind.sleepEnded));
      state = state.withoutSleepTimer();
      if (!wasPlaying) {
        // Already paused by hand. A shake must not start the book again.
        _stopWatchingShakes();
        return;
      }
      _sleepEndedAt = DateTime.now();
      _shakeGraceTimer?.cancel();
      _shakeGraceTimer = Timer(_shakeGrace, _stopWatchingShakes);
    });
  }

  /// Turns the shake sensor on for as long as a timed sleep timer runs.
  void _watchShakes() {
    _shakeGraceTimer?.cancel();
    if (_shakeSub != null || !ref.read(settingsProvider).shakeToReset) return;
    _shakeSub = _bridge.shakes().listen(
      (_) => _onShake(),
      onError: (Object e) {
        debugPrint('Shake detection unavailable: $e');
        _stopWatchingShakes();
      },
    );
  }

  void _stopWatchingShakes() {
    _shakeGraceTimer?.cancel();
    _shakeGraceTimer = null;
    _shakeSub?.cancel();
    _shakeSub = null;
  }

  /// A shake starts the sleep timer over. Shortly after the timer has
  /// stopped the narration, it also brings the narration back.
  void _onShake() {
    if (_disposed || _sleepMinutes <= 0) return;
    if (!ref.read(settingsProvider).shakeToReset) return;

    final stopped = state.sleepTimerEndTime == null;
    if (stopped) {
      final endedAt = _sleepEndedAt;
      if (endedAt == null || DateTime.now().difference(endedAt) > _shakeGrace) {
        return;
      }
    }

    _shakeGraceTimer?.cancel();
    _sleepEndedAt = null;
    final endTime = DateTime.now().add(Duration(minutes: _sleepMinutes));
    state = state.copyWith(sleepTimerEndTime: endTime, stopAtChapterEnd: false);
    _armSleepTimer(endTime);
    _recordEvent(PlaybackEventKind.shook);
    if (stopped && !state.isPlaying) unawaited(resume());
  }

  /// Adds [minutes] to a running timer, or starts one if none is set.
  void extendSleepTimer(int minutes) {
    final end = state.sleepTimerEndTime;
    if (end == null) {
      setSleepTimer(minutes);
      return;
    }
    final next = end.add(Duration(minutes: minutes));
    state = state.copyWith(sleepTimerEndTime: next);
    _armSleepTimer(next);
  }

  /// Keeps reading to the end of this chapter and stops there. A clock-based
  /// timer cuts off mid-sentence, which is the one thing a bedtime timer
  /// should not do to a story.
  void sleepAtChapterEnd() {
    _cancelSleepTimer();
    _stopWatchingShakes();
    state = state.withoutSleepTimer().copyWith(stopAtChapterEnd: true);
    _recordEvent(PlaybackEventKind.sleepOn);
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  // ------------------------------------------------------------------ helpers

  /// The book may have been deleted while it was still playing, so every
  /// lookup has to tolerate a miss rather than throwing into an async gap.
  Book? _bookFor(Chapter chapter) {
    for (final book in ref.read(libraryProvider).books) {
      if (book.id == chapter.bookId) return book;
    }
    return null;
  }

  /// Primary language subtag of the book [chapter] belongs to.
  ///
  /// A book with no language of its own — every PDF, and anything imported
  /// before detection existed — has it worked out from the text once, and the
  /// answer is saved so the next launch does not have to ask again.
  String? _languageCodeFor(Chapter chapter) {
    final book = _bookFor(chapter);
    final declared = primaryLanguageCode(book?.language);
    if (declared != null) return declared;

    return _detectedLanguage.putIfAbsent(chapter.bookId, () {
      final detected = book == null
          ? detectLanguage(chapter.textContent)
          : detectBookLanguage([for (final c in book.chapters) c.textContent]);
      if (detected != null && book != null) {
        unawaited(
          ref.read(libraryProvider.notifier).setBookLanguage(book.id, detected),
        );
      }
      return detected;
    });
  }

  /// The utterances for one chunk of [chapter], with every speech rule the
  /// user has switched on applied. Empty when there is nothing to say.
  List<SpeechSegment> _segmentsFor(Chapter chapter, TextChunk chunk) {
    final settings = ref.read(settingsProvider);
    final book = _bookFor(chapter);
    final isPdf = book?.filePath.toLowerCase().endsWith('.pdf') ?? false;
    final language = _languageCodeFor(chapter);

    if (_contextChapterId != chapter.id) {
      _contextChapterId = chapter.id;
      _repeatedLines =
          isPdf ? findRepeatedLines(chapter.textContent) : const {};
      _dialogue = null;
    }

    final dialogue = settings.dialogueVoiceEnabled
        ? (_dialogue ??= findDialogue(chapter.textContent, language: language))
        : const <DialogueRange>[];

    return buildSpeech(
      chunk,
      SpeechOptions(
        language: language,
        skipFootnotes: settings.skipFootnotes,
        skipUrls: settings.skipUrls,
        // Page numbers and running headers only exist in text lifted from a
        // PDF. In an EPUB a bare "12" is a chapter heading.
        skipPageFurniture: settings.skipPageFurniture && isPdf,
        expandAbbreviations: settings.expandAbbreviations,
        romanNumerals: settings.romanNumerals,
        pronunciations: ref.read(pronunciationProvider),
        repeatedLines: _repeatedLines,
      ),
      dialogue: dialogue,
    );
  }

  /// Words a minute at speed 1.0 for the book being read: what this session
  /// has measured, else what earlier sessions saved, else a default.
  double get _wordsPerMinute {
    final chapter = state.currentChapter;
    final language = chapter == null ? null : _languageCodeFor(chapter);
    return _pace[language ?? unknownLanguageKey] ??
        wordsPerMinuteFor(ref.read(settingsProvider).wordsPerMinute, language);
  }

  /// Folds the chunk that just finished into the measured pace. Only a chunk
  /// that played from its first word to its last without interruption
  /// counts, and one too short to time reliably is ignored.
  void _recordPace() {
    if (_clockedUtterance != _utterance || !_chunkClock.isRunning) return;
    _chunkClock.stop();

    final chapter = state.currentChapter;
    final milliseconds = _chunkClock.elapsedMilliseconds;
    if (chapter == null || milliseconds < 1500 || state.playbackSpeed <= 0) {
      return;
    }

    var words = 0;
    for (final segment in _segments) {
      words += countWords(segment.text);
    }
    if (words < 6) return;

    final sample = words / (milliseconds / 60000) / state.playbackSpeed;
    if (sample < minPlausibleWordsPerMinute ||
        sample > maxPlausibleWordsPerMinute) {
      return;
    }

    final key = _languageCodeFor(chapter) ?? unknownLanguageKey;
    _pace[key] = blendPace(_wordsPerMinute, sample);
    _unsavedPace.add(key);
  }

  void _savePace() {
    if (_disposed || _unsavedPace.isEmpty) return;
    final settings = ref.read(settingsProvider.notifier);
    for (final key in _unsavedPace) {
      final pace = _pace[key];
      if (pace != null) unawaited(settings.setMeasuredPace(key, pace));
    }
    _unsavedPace.clear();
  }

  /// Volume for the next utterance: full, except over the last stretch of a
  /// timed sleep timer, where it steps down so the narration fades out
  /// rather than stopping dead.
  double _volumeNow(PlaybackSettings settings) {
    final end = state.sleepTimerEndTime;
    if (!settings.sleepFade || end == null) return 1.0;

    final left = end.difference(DateTime.now()).inMilliseconds;
    if (left >= _fadeWindow.inMilliseconds) return 1.0;

    final fraction = (left / _fadeWindow.inMilliseconds).clamp(0.15, 1.0);
    // Twentieths, so the float is stable enough to compare with the last one.
    return (fraction * 20).round() / 20;
  }

  /// Silence to leave before [next] when it opens a new paragraph.
  Duration _pauseBetween(TextChunk previous, TextChunk next) {
    final milliseconds = ref.read(settingsProvider).paragraphPauseMs;
    final chapter = state.currentChapter;
    if (milliseconds <= 0 || chapter == null) return Duration.zero;

    return startsNewParagraph(chapter.textContent, previous, next)
        ? Duration(milliseconds: milliseconds)
        : Duration.zero;
  }

  /// Character offset of the chunk being spoken, within the chapter text.
  int get _currentOffset {
    final chunks = state.currentChunks;
    if (chunks.isEmpty) return 0;
    final index = state.currentChunkIndex.clamp(0, chunks.length - 1);
    return chunks[index].start;
  }

  void _clearSpokenWord() {
    if (_disposed) return;
    ref.read(spokenWordProvider.notifier).clear();
  }

  /// Writes the position both ways: the chunk index for a quick resume and the
  /// character offset, which survives a change to the chunking rules.
  Future<void> _savePosition({int? charOffset}) async {
    final chapter = state.currentChapter;
    if (chapter == null || _disposed) return;
    // The book was deleted while it was loaded; there is no row to save to.
    if (_bookFor(chapter) == null) return;

    try {
      await ref.read(databaseServiceProvider).savePlaybackState(
            chapter.bookId,
            chapter.id,
            state.currentChunkIndex,
            charOffset ?? _currentOffset,
          );
    } catch (e) {
      // The narration goes on, but the listener has to know their place is
      // not being kept.
      if (_disposed) return;
      state = state.copyWith(
        errorMessage: 'Your place could not be saved: ${describeError(e)}',
      );
      return;
    }
    if (_disposed) return;
    ref.invalidate(recentPlaybackProvider);
  }

  /// Refreshes the progress shown on the library cards. Called at chapter
  /// boundaries rather than per sentence: it re-queries every book, and the
  /// library grid stays alive behind the player.
  void _refreshLibraryProgress() {
    if (_disposed) return;
    ref.invalidate(libraryProgressProvider);
  }

  // ------------------------------------------------------- lock screen timing

  /// An estimate from the word count and the measured pace. The engine
  /// reports no duration, so nothing in the app depends on this being exact.
  Duration get _chapterDuration => durationForWords(
        state.currentChapter?.wordCount ?? 0,
        wordsPerMinute: _wordsPerMinute,
        speed: state.playbackSpeed,
      );

  Duration get _positionInChapter {
    final chapter = state.currentChapter;
    if (chapter == null || chapter.textContent.isEmpty) return Duration.zero;

    final total = _chapterDuration.inMilliseconds;
    if (total <= 0) return Duration.zero;

    final fraction =
        (_currentOffset / chapter.textContent.length).clamp(0.0, 1.0);
    return Duration(milliseconds: (total * fraction).round());
  }

  void _updateAudioServiceState(bool playing) {
    final chapter = state.currentChapter;
    if (chapter == null) return;
    final bookTitle = _bookFor(chapter)?.title ?? 'Unknown Book';

    audioHandler?.mediaItem.add(MediaItem(
      id: chapter.id,
      title: chapter.title,
      artist: bookTitle,
      // An estimate from the word count. The old placeholder of ten hours
      // made the notification's progress bar permanently read 0%.
      duration: _chapterDuration,
    ));

    audioHandler?.playbackState.add(PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.rewind,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.fastForward,
        MediaControl.skipToNext,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [1, 2, 3],
      processingState: AudioProcessingState.ready,
      playing: playing,
      updatePosition: _positionInChapter,
      bufferedPosition: _chapterDuration,
      // The duration above is already expressed at the current speed, so one
      // second of real time is one second of it.
      speed: playing ? 1.0 : 0.0,
    ));
  }

  /// Handles a drag on the notification's progress bar.
  Future<void> seekToPosition(Duration position) async {
    final chapter = state.currentChapter;
    if (chapter == null || chapter.textContent.isEmpty) return;
    if (state.currentChunks.isEmpty) return;

    final total = _chapterDuration.inMilliseconds;
    if (total <= 0) return;

    final fraction = (position.inMilliseconds / total).clamp(0.0, 1.0);
    final offset = (fraction * chapter.textContent.length).round();
    await _seekToChunk(chunkIndexForOffset(state.currentChunks, offset));
  }

  // ----------------------------------------------------------------- playback

  /// Stops whatever the engine is saying. Completion callbacks that arrive
  /// while this is in flight are for the utterance being cut off.
  Future<void> _flushEngine() async {
    _stopStartWatch();
    _flushes++;
    _awaitingCompletion = false;
    try {
      await _ttsService.stop();
    } finally {
      _flushes--;
    }
  }

  void _stopStartWatch() {
    _startWatch?.cancel();
    _startWatch = null;
  }

  /// Stops at the sentence the engine failed on and says why. The place is
  /// kept, so playing again after changing the voice tries it once more.
  Future<void> _onSpeechFailed(Object? error) async {
    if (_disposed || !state.isPlaying) return;
    debugPrint('Speech failed: $error');
    final stopped = pause();
    state = state.copyWith(errorMessage: speechErrorMessage(error));
    await stopped;
  }

  /// Narrates the current chunk from its first word.
  ///
  /// With [flush] the engine is stopped first: speaking over a live utterance
  /// makes Android cancel the old one, and the completion of that cancelled
  /// utterance would otherwise advance the chunk index a second time. It is
  /// left out only when the previous utterance ended on its own.
  ///
  /// Chunks with nothing pronounceable in them are stepped over, so a row of
  /// asterisks or a skipped page number does not stall the narration.
  Future<void> _speakCurrentChunk({
    bool flush = true,
    Duration pauseBefore = Duration.zero,
  }) async {
    final utterance = ++_utterance;

    if (flush) {
      await _flushEngine();
      if (utterance != _utterance || _disposed) return;
    }

    if (pauseBefore > Duration.zero) {
      await Future<void>.delayed(pauseBefore);
      if (utterance != _utterance || _disposed || !state.isPlaying) return;
    }

    final chapter = state.currentChapter;
    if (chapter == null) return;

    final chunks = state.currentChunks;
    var index = state.currentChunkIndex;
    var segments = const <SpeechSegment>[];
    while (index < chunks.length) {
      segments = _segmentsFor(chapter, chunks[index]);
      if (segments.isNotEmpty) break;
      index++;
    }

    if (index >= chunks.length) {
      await _onChapterFinished();
      return;
    }
    if (index != state.currentChunkIndex) {
      state = state.copyWith(currentChunkIndex: index);
    }

    _segments = segments;
    _segmentIndex = 0;
    _chunkClock
      ..reset()
      ..start();
    _clockedUtterance = utterance;

    await _speakSegment(utterance);
  }

  Future<void> _speakSegment(int utterance) async {
    try {
      await _speakSegmentNow(utterance);
    } catch (e) {
      if (utterance == _utterance) await _onSpeechFailed(e);
    }
  }

  Future<void> _speakSegmentNow(int utterance) async {
    final segment = _segments[_segmentIndex];
    final settings = ref.read(settingsProvider);

    final pitch = (state.playbackPitch *
            (segment.isDialogue ? settings.dialoguePitch : 1.0))
        .clamp(0.5, 2.0);
    if (pitch != _enginePitch) {
      await _ttsService.setPitch(pitch);
      _enginePitch = pitch;
    }

    final volume = _volumeNow(settings);
    if (volume != _engineVolume) {
      await _ttsService.setVolume(volume);
      _engineVolume = volume;
    }

    if (utterance != _utterance || _disposed || !state.isPlaying) return;

    _awaitingCompletion = true;
    _stopStartWatch();
    _startWatch = Timer(_startTimeout, () {
      if (utterance != _utterance) return;
      unawaited(_onSpeechFailed('No answer from the speech engine'));
    });
    await _ttsService.speak(segment.text);
  }

  Future<void> _onUtteranceFinished() async {
    if (_flushes > 0) return;
    if (!_awaitingCompletion) return;
    _awaitingCompletion = false;
    _stopStartWatch();
    if (!state.isPlaying) return;

    if (_segmentIndex + 1 < _segments.length) {
      _segmentIndex++;
      await _speakSegment(_utterance);
      return;
    }

    _recordPace();

    final chunks = state.currentChunks;
    final index = state.currentChunkIndex;
    if (index + 1 < chunks.length) {
      final pause = _pauseBetween(chunks[index], chunks[index + 1]);
      state = state.copyWith(currentChunkIndex: index + 1);
      _clearSpokenWord();

      unawaited(_savePosition());

      // The previous utterance ended on its own, so no flush is needed here.
      await _speakCurrentChunk(flush: false, pauseBefore: pause);
    } else {
      await _onChapterFinished();
    }
  }

  Future<void> _onChapterFinished() async {
    final utterance = _utterance;
    final chapter = state.currentChapter;
    final book = chapter == null ? null : _bookFor(chapter);

    // Anchor the saved position at the very end of the text, so a finished
    // book reads as finished rather than stopping a sentence short.
    if (chapter != null) {
      await _savePosition(charOffset: chapter.textContent.length);
      // Paused, or moved somewhere else, while the position was being saved.
      if (_disposed || utterance != _utterance || !state.isPlaying) return;
    }
    _refreshLibraryProgress();

    if (chapter == null || book == null) {
      await _stopPlayback();
      return;
    }

    if (state.stopAtChapterEnd) {
      state = state.copyWith(stopAtChapterEnd: false);
      _atChapterEnd = true;
      await _stopPlayback();
      _recordEvent(PlaybackEventKind.sleepEnded);
      return;
    }

    final currentIndex = chapter.index;
    if (currentIndex + 1 < book.chapters.length) {
      final nextChapter = book.chapters[currentIndex + 1];
      // A chapter break gets twice the breath a paragraph does.
      final pause = ref.read(settingsProvider).paragraphPauseMs * 2;
      await playChapter(
        nextChapter,
        forceRestart: true,
        pauseBefore: Duration(milliseconds: pause),
      );
    } else {
      _atChapterEnd = true;
      await _stopPlayback();
      _recordEvent(PlaybackEventKind.finished);
    }
  }

  Future<void> _stopPlayback() async {
    ++_utterance;
    _awaitingCompletion = false;
    _stopTimer();
    _savePace();
    state = state.copyWith(isPlaying: false);
    _clearSpokenWord();
    _updateAudioServiceState(false);
    await _setSessionActive(false);
  }

  Future<void> skipToNextChapter() async {
    final chapter = state.currentChapter;
    if (chapter == null) return;
    final book = _bookFor(chapter);
    if (book == null) return;

    if (chapter.index + 1 < book.chapters.length) {
      _rememberJumpOrigin();
      await playChapter(
        book.chapters[chapter.index + 1],
        forceRestart: true,
        autoPlay: state.isPlaying,
      );
    }
  }

  Future<void> skipToPreviousChapter() async {
    final chapter = state.currentChapter;
    if (chapter == null) return;
    final book = _bookFor(chapter);
    if (book == null) return;

    if (chapter.index - 1 >= 0) {
      _rememberJumpOrigin();
      await playChapter(
        book.chapters[chapter.index - 1],
        forceRestart: true,
        autoPlay: state.isPlaying,
      );
    }
  }

  /// [savedAtMs] is when the position being opened was last saved. Passing it
  /// lets narration step back a little after a long absence, the same as it
  /// does when resuming from a pause.
  ///
  /// [keepSavedPosition] is for a book that is only being opened. Looking at
  /// a book changes nothing worth saving, and saving anyway would stamp it
  /// with the current time, losing how long the listener has been away, and
  /// would mark a finished book as not started.
  Future<void> playChapter(
    Chapter chapter, {
    int startingChunkIndex = 0,
    int? startingCharOffset,
    bool forceRestart = false,
    bool autoPlay = true,
    int? savedAtMs,
    bool keepSavedPosition = false,
    Duration pauseBefore = Duration.zero,
  }) async {
    final opening = ++_openings;
    final pauses = _pauses;
    await _initialSettings;
    if (_disposed || opening != _openings) return;

    if (!forceRestart &&
        state.currentChapter?.id == chapter.id &&
        startingCharOffset == null) {
      if (!state.isPlaying && autoPlay && pauses == _pauses) {
        await resume();
      }
      return;
    }

    await _applyVoiceForBookOf(chapter);
    if (_disposed || opening != _openings) return;
    await _applySpeedForBookOf(chapter);
    if (_disposed || opening != _openings) return;
    if (pauses != _pauses) autoPlay = false;
    final wasPlaying = state.isPlaying;

    final chunks = chunkWithOffsets(chapter.textContent);

    // A stored character offset wins over a stored index: the index is only
    // meaningful for the exact chunking that produced it.
    if (startingCharOffset != null) {
      startingChunkIndex = chunkIndexForOffset(chunks, startingCharOffset);
    } else if (startingChunkIndex >= chunks.length || startingChunkIndex < 0) {
      startingChunkIndex = 0;
    }

    _pausedAt = null;
    if (savedAtMs != null && savedAtMs > 0 && chunks.isNotEmpty) {
      final savedAt = DateTime.fromMillisecondsSinceEpoch(savedAtMs);
      if (autoPlay) {
        if (ref.read(settingsProvider).autoRewind) {
          startingChunkIndex = rewindChunkIndex(
            chunks,
            startingChunkIndex,
            autoRewindWords(DateTime.now().difference(savedAt)),
          );
        }
      } else {
        // Opened but not started: leave the stepping back to resume(). Doing
        // it here as well would move the position every time the book was
        // opened and closed without being played.
        _pausedAt = savedAt;
      }
    }

    // From here the chunks belong to the new chapter. Whatever the engine is
    // still saying belongs to the old one, and its completion must not be
    // read as "advance to the next chunk" of this one.
    final utterance = ++_utterance;
    _awaitingCompletion = false;
    _atChapterEnd = false;
    // Seconds not yet written were spent on the chapter being left.
    _stopTimer();
    if (autoPlay) _pausedByInterruption = false;

    // "Back to" cannot lead into another book.
    final sameBook = state.currentChapter?.bookId == chapter.bookId;
    if (!sameBook) _jumpBackTimer?.cancel();

    state = state.copyWith(
      currentChapter: chapter,
      isPlaying: autoPlay,
      currentChunks: chunks,
      currentChunkIndex: startingChunkIndex,
      clearJumpBack: !sameBook,
      clearError: true,
    );
    _clearSpokenWord();
    _updateAudioServiceState(autoPlay);
    if (autoPlay) {
      _startTimer();
      if (!wasPlaying) _recordEvent(PlaybackEventKind.play);
      await _setSessionActive(true);
    } else if (wasPlaying) {
      _savePace();
      await _setSessionActive(false);
    }
    if (_disposed || utterance != _utterance) return;

    if (autoPlay || !keepSavedPosition) await _savePosition();
    _refreshLibraryProgress();
    if (_disposed || utterance != _utterance) return;

    if (autoPlay) {
      // An empty chapter falls straight through to the next one.
      await _speakCurrentChunk(pauseBefore: pauseBefore);
    } else {
      // Opening a chapter without playing must not leave the engine reading
      // whatever was queued before.
      ++_utterance;
      await _flushEngine();
    }
  }

  /// Jumps to a character offset inside the chapter already loaded, or opens
  /// [chapter] there. Used by search results and bookmarks.
  Future<void> jumpTo(Chapter chapter, int charOffset, {bool play = false}) async {
    _rememberJumpOrigin();
    if (state.currentChapter?.id != chapter.id) {
      await playChapter(
        chapter,
        startingCharOffset: charOffset,
        forceRestart: true,
        autoPlay: play,
      );
      return;
    }

    await _seekToChunk(chunkIndexForOffset(state.currentChunks, charOffset));
    if (play && !state.isPlaying) await resume();
  }

  /// Switches to a voice matching the book's own language, so a Romanian book
  /// is not narrated by the English voice left over from the previous one.
  ///
  /// The choice is applied to the engine only, never written to user_stats:
  /// the saved preference stays the user's manual fallback.
  Future<void> _applyVoiceForBookOf(Chapter chapter) async {
    final picked = _voiceByBook[chapter.bookId];
    if (picked != null) {
      if (picked['name'] == state.voiceName &&
          picked['locale'] == state.voiceLocale) {
        return;
      }
      if (await _useVoice(picked)) return;
      _voiceByBook.remove(chapter.bookId);
    }

    final code = _languageCodeFor(chapter);

    if (code == null) {
      // No language in the metadata and none recognisable in the text. Fall
      // back to the saved preference rather than leaving the book with a
      // voice auto-selected for some other book's language.
      final preferred = _preferredVoice;
      if (preferred != null && preferred['locale'] != state.voiceLocale) {
        await _useVoice(preferred);
      }
      return;
    }

    await _useVoiceForLanguage(code, _bookFor(chapter)?.language);
  }

  /// Switches the engine to a voice for [code], preferring the region in
  /// [preferredLocale] when the device has more than one.
  Future<void> _useVoiceForLanguage(String code, String? preferredLocale) async {
    // Already narrating in that language, so leave the current voice alone.
    if (primaryLanguageCode(state.voiceLocale) == code) return;

    final remembered = _voiceByLanguage[code];
    if (remembered != null) {
      if (await _useVoice(remembered)) return;
      _voiceByLanguage.remove(code);
    }

    final request = ++_voiceRequests;
    try {
      final match = pickVoiceForLanguage(
        await _ttsService.getVoices(),
        code,
        preferredLocale: preferredLocale,
      );
      if (_disposed || request != _voiceRequests) return;
      // Nothing installed for this language: keep the current voice rather
      // than leaving the engine with nothing to speak with.
      if (match == null) return;

      _voiceByLanguage[code] = match;
      await _useVoice(match);
    } catch (e) {
      // Voice listing is best-effort; playback matters more.
    }
  }

  /// Applies this book's own speed, falling back to the global default. A
  /// dense non-fiction book and a novel rarely want the same pace.
  Future<void> _applySpeedForBookOf(Chapter chapter) async {
    final speed = _bookFor(chapter)?.playbackSpeed ?? _defaultSpeed;
    if (speed == state.playbackSpeed) return;

    state = state.copyWith(playbackSpeed: speed);
    await _ttsService.setSpeechRate(speed);
  }

  /// Called once the message has been shown, so that the same thing going
  /// wrong again is shown again.
  void dismissError() {
    if (state.errorMessage != null) state = state.copyWith(clearError: true);
  }

  /// False when the engine does not have [voice] and kept the one it had.
  ///
  /// The state changes before the engine confirms, so a book opened in the
  /// meantime compares against the voice that is on its way.
  Future<bool> _useVoice(Map<String, String> voice) async {
    final request = ++_voiceRequests;
    final previousName = state.voiceName;
    final previousLocale = state.voiceLocale;
    state = state.copyWith(
      voiceName: voice['name'],
      voiceLocale: voice['locale'],
    );

    var accepted = false;
    try {
      accepted = await _ttsService.setVoice(voice);
    } finally {
      // The engine can also throw, and has not switched then either.
      if (!accepted && !_disposed && request == _voiceRequests) {
        state = state.withVoice(previousName, previousLocale);
      }
    }
    return accepted;
  }

  /// Sets the narration speed for the book being read, and makes it the
  /// starting point for books that have no speed of their own yet.
  Future<void> setSpeed(double speed) async {
    state = state.copyWith(playbackSpeed: speed);
    await _ttsService.setSpeechRate(speed);

    _defaultSpeed = speed;
    await ref
        .read(databaseServiceProvider)
        .modifyUserStats((stats) => stats.copyWith(preferredSpeed: speed));

    final chapter = state.currentChapter;
    if (chapter != null) {
      await ref
          .read(libraryProvider.notifier)
          .setBookSpeed(chapter.bookId, speed);
    }

    // The lock screen's estimate is derived from the speed.
    _updateAudioServiceState(state.isPlaying);

    if (state.isPlaying && state.currentChunks.isNotEmpty) {
      await _speakCurrentChunk();
    }
  }

  Future<void> setPitch(double pitch) async {
    state = state.copyWith(playbackPitch: pitch);
    await _ttsService.setPitch(pitch);
    _enginePitch = pitch;

    await ref
        .read(databaseServiceProvider)
        .modifyUserStats((stats) => stats.copyWith(preferredPitch: pitch));

    if (state.isPlaying && state.currentChunks.isNotEmpty) {
      await _speakCurrentChunk();
    }
  }

  /// Makes [voice] the narrator. False, with the reason in
  /// [PlayerState.errorMessage], when the engine would not take it.
  Future<bool> setVoice(Map<String, String> voice) async {
    var accepted = false;
    try {
      accepted = await _useVoice(voice);
    } catch (e) {
      debugPrint('Voice not set: $e');
    }
    if (_disposed) return false;
    if (!accepted) {
      state = state.copyWith(
        errorMessage: 'The speech engine no longer has that voice.',
      );
      return false;
    }

    final chapter = state.currentChapter;
    if (chapter != null) _voiceByBook[chapter.bookId] = voice;
    _preferredVoice = voice;
    final code = primaryLanguageCode(voice['locale']);
    if (code != null) _voiceByLanguage[code] = voice;

    await ref.read(databaseServiceProvider).modifyUserStats(
          (stats) => stats.copyWith(
            preferredVoiceName: voice['name'],
            preferredVoiceLocale: voice['locale'],
          ),
        );

    if (state.isPlaying && state.currentChunks.isNotEmpty) {
      await _speakCurrentChunk();
    }
    return true;
  }

  /// Says [text] once, outside the book, so a pronunciation can be checked
  /// before it is saved. [language] picks the voice the entry is meant for.
  Future<void> preview(String text, {String? language}) async {
    if (text.trim().isEmpty) return;
    await _initialSettings;
    if (state.isPlaying) await pause();

    try {
      await _speakPreview(text, language);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(errorMessage: speechErrorMessage(e));
    }
  }

  Future<void> _speakPreview(String text, String? language) async {
    ++_utterance;
    await _flushEngine();
    if (language != null) await _useVoiceForLanguage(language, null);

    // The engine may have been left on a dialogue pitch or a faded volume.
    if (_enginePitch != state.playbackPitch) {
      await _ttsService.setPitch(state.playbackPitch);
      _enginePitch = state.playbackPitch;
    }
    if (_engineVolume != 1.0) {
      await _ttsService.setVolume(1.0);
      _engineVolume = 1.0;
    }

    await _ttsService.speak(text);
  }

  /// Stops narration. [releaseFocus] is false only when pausing for an
  /// interruption, where the audio focus request has to stay registered.
  ///
  /// [reason] is what the listening history records the stop as.
  Future<void> pause({
    bool releaseFocus = true,
    PlaybackEventKind reason = PlaybackEventKind.pause,
  }) async {
    final wasPlaying = state.isPlaying;
    ++_pauses;
    ++_utterance;
    if (releaseFocus) _pausedByInterruption = false;

    // Everything that can be done at once is, before waiting for the engine:
    // whoever plays something in the meantime must not have it undone here.
    Future<void>? saved;
    if (wasPlaying) {
      _stopTimer();
      _savePace();
      _pausedAt = DateTime.now();
      _recordEvent(reason);
      // Only a pause moves the saved position. Stopping what is already
      // stopped would put a finished book back to its last sentence.
      saved = _savePosition();
    }
    state = state.copyWith(isPlaying: false);
    _clearSpokenWord();
    _updateAudioServiceState(false);

    await _flushEngine();
    if (releaseFocus && !state.isPlaying) await _setSessionActive(false);
    if (saved != null) {
      await saved;
      _refreshLibraryProgress();
    }
  }

  Future<void> resume() async {
    final opening = _openings;
    final pauses = _pauses;
    await _initialSettings;
    if (_disposed || opening != _openings || pauses != _pauses) return;

    final current = state.currentChapter;
    if (current == null) return;
    if (_atChapterEnd) {
      await playChapter(_chapterAfter(current), forceRestart: true);
      return;
    }
    if (state.currentChunks.isEmpty) {
      // Nothing to read here; this falls through to the next chapter.
      await playChapter(current, forceRestart: true);
      return;
    }

    // A pronunciation preview may have left the engine on another language's
    // voice. This returns at once when the voice already matches the book.
    await _applyVoiceForBookOf(current);
    if (_disposed || opening != _openings || pauses != _pauses) return;

    final chunks = state.currentChunks;
    var index = state.currentChunkIndex.clamp(0, chunks.length - 1);

    // After a break, start a little way back. The longer the break, the more
    // of the thread has been lost.
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt != null && ref.read(settingsProvider).autoRewind) {
      index = rewindChunkIndex(
        chunks,
        index,
        autoRewindWords(DateTime.now().difference(pausedAt)),
      );
    }

    final wasPlaying = state.isPlaying;
    final utterance = ++_utterance;
    _pausedByInterruption = false;
    state = state.copyWith(
      isPlaying: true,
      currentChunkIndex: index,
      clearError: true,
    );
    _startTimer();
    _updateAudioServiceState(true);
    if (!wasPlaying) _recordEvent(PlaybackEventKind.play);
    await _setSessionActive(true);
    if (_disposed || utterance != _utterance) return;
    await _speakCurrentChunk();
  }

  /// Where to go on from the end of [chapter]: the next one, or the first
  /// once the book is finished.
  Chapter _chapterAfter(Chapter chapter) {
    final chapters = _bookFor(chapter)?.chapters ?? const [];
    if (chapters.isEmpty) return chapter;
    final next = chapter.index + 1;
    return next < chapters.length ? chapters[next] : chapters.first;
  }

  /// Leaves the loaded book at its very end, as if it had been listened to.
  Future<void> finishBook() async {
    final chapter = state.currentChapter;
    final book = chapter == null ? null : _bookFor(chapter);
    if (book == null) return;

    await pause();
    final last = book.chapters.last;
    await playChapter(
      last,
      startingCharOffset: last.textContent.length,
      forceRestart: true,
      autoPlay: false,
      keepSavedPosition: true,
    );
    if (_disposed || state.currentChapter?.id != last.id) return;
    _atChapterEnd = true;
    await _savePosition(charOffset: last.textContent.length);
  }

  /// Stops and lets go of [bookId], which is about to be deleted.
  Future<void> closeBook(String bookId) async {
    if (state.currentChapter?.bookId != bookId) return;
    ++_openings;
    await pause();
    if (_disposed || state.currentChapter?.bookId != bookId) return;

    _jumpBackTimer?.cancel();
    _pausedAt = null;
    _atChapterEnd = false;
    state = PlayerState(
      playbackSpeed: state.playbackSpeed,
      playbackPitch: state.playbackPitch,
      voiceName: state.voiceName,
      voiceLocale: state.voiceLocale,
      sleepTimerEndTime: state.sleepTimerEndTime,
    );
    // An idle player has no notification.
    audioHandler?.mediaItem.add(null);
    audioHandler?.playbackState.add(PlaybackState());
  }

  Future<void> fastForward() async {
    if (state.currentChunks.isEmpty) return;

    await _seekToChunk(forwardChunkIndex(
      state.currentChunks,
      state.currentChunkIndex,
      ref.read(settingsProvider).skipWords,
    ));
  }

  Future<void> rewind() async {
    if (state.currentChunks.isEmpty) return;

    await _seekToChunk(rewindChunkIndex(
      state.currentChunks,
      state.currentChunkIndex,
      ref.read(settingsProvider).skipWords,
    ));
  }

  /// Moves to a point in the chapter, 0.0 to 1.0, from the seek bar.
  Future<void> seekToFraction(double fraction) async {
    final chapter = state.currentChapter;
    if (chapter == null || state.currentChunks.isEmpty) return;
    _rememberJumpOrigin();
    final offset =
        (fraction.clamp(0.0, 1.0) * chapter.textContent.length).round();
    await _seekToChunk(chunkIndexForOffset(state.currentChunks, offset));
  }

  /// Opens [chapter] from its start, keeping playback running if it was.
  Future<void> openChapter(Chapter chapter) async {
    if (state.currentChapter?.id == chapter.id) return;
    _rememberJumpOrigin();
    await playChapter(
      chapter,
      forceRestart: true,
      autoPlay: state.isPlaying,
    );
  }

  /// Notes where the listener is before a seek or jump, so the "Back to"
  /// chip can return them there.
  void _rememberJumpOrigin() {
    final chapter = state.currentChapter;
    if (chapter == null || state.currentChunks.isEmpty) return;

    _jumpBackTimer?.cancel();
    _jumpBackTimer = Timer(_jumpBackWindow, () {
      if (!_disposed) state = state.copyWith(clearJumpBack: true);
    });
    state = state.copyWith(
      jumpBack: JumpBack(
        chapterId: chapter.id,
        chapterIndex: chapter.index,
        charOffset: _currentOffset,
        position: _positionInChapter,
      ),
    );
  }

  /// Returns to where the listener was before the last seek or jump.
  Future<void> undoJump() async {
    final back = state.jumpBack;
    if (back == null) return;
    _jumpBackTimer?.cancel();
    state = state.copyWith(clearJumpBack: true);

    final current = state.currentChapter;
    if (current?.id == back.chapterId) {
      await _seekToChunk(
        chunkIndexForOffset(state.currentChunks, back.charOffset),
      );
      return;
    }

    final book = current == null ? null : _bookFor(current);
    if (book == null) return;
    for (final chapter in book.chapters) {
      if (chapter.id == back.chapterId) {
        await playChapter(
          chapter,
          startingCharOffset: back.charOffset,
          forceRestart: true,
          autoPlay: state.isPlaying,
        );
        return;
      }
    }
  }

  /// Narration pace at speed 1.0 for the book being read, as the player
  /// estimates it. Exposed so the screen's times match the lock screen's.
  double get wordsPerMinute => _wordsPerMinute;

  // ------------------------------------------------------------------ history

  /// Files an entry in the book's listening history. Best-effort: a failed
  /// write loses one line of history and must not interrupt playback.
  void _recordEvent(PlaybackEventKind kind) {
    final chapter = state.currentChapter;
    if (chapter == null || _disposed) return;

    final event = PlaybackEvent(
      bookId: chapter.bookId,
      chapterId: chapter.id,
      charOffset: _currentOffset,
      kind: kind,
      createdAt: DateTime.now(),
    );
    unawaited(_writeEvent(event));
  }

  Future<void> _writeEvent(PlaybackEvent event) async {
    try {
      await ref.read(databaseServiceProvider).addPlaybackEvent(event);
      if (!_disposed) ref.invalidate(playbackEventsProvider(event.bookId));
    } catch (e) {
      debugPrint('Could not record playback event: $e');
    }
  }

  Future<void> _seekToChunk(int newIndex) async {
    if (state.currentChunks.isEmpty) return;
    final index = newIndex.clamp(0, state.currentChunks.length - 1);

    // A position the listener chose is where they want to start. Stepping
    // back from it on resume would undo the choice.
    _pausedAt = null;
    _atChapterEnd = false;

    state = state.copyWith(currentChunkIndex: index);
    _clearSpokenWord();

    unawaited(_savePosition());
    _updateAudioServiceState(state.isPlaying);

    if (state.isPlaying) {
      await _speakCurrentChunk();
    } else {
      ++_utterance;
      await _flushEngine();
    }
  }
}

final playerProvider = NotifierProvider<PlayerNotifier, PlayerState>(() {
  return PlayerNotifier();
});
