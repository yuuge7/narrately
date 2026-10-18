/// How narration behaves, as opposed to what is being narrated.
///
/// Stored one key per row in the `settings` table rather than as columns on
/// `user_stats`: that table is a single row rewritten whole by two notifiers,
/// and every column added to it is one more value a stale copy can revert.
class PlaybackSettings {
  /// Roughly how many words the skip buttons move.
  final int skipWords;

  /// Silence left between paragraphs, in milliseconds. Zero for none.
  final int paragraphPauseMs;

  /// Step back a little when resuming after a break.
  final bool autoRewind;

  /// Pitch multiplier for quoted speech. 1.0 leaves dialogue alone.
  final double dialoguePitch;

  /// Lower the volume over the last minute of a timed sleep timer.
  final bool sleepFade;

  /// Shaking the phone starts a timed sleep timer over, and brings back
  /// narration that one has just stopped.
  final bool shakeToReset;

  final bool skipFootnotes;
  final bool skipUrls;
  final bool skipPageFurniture;
  final bool expandAbbreviations;
  final bool romanNumerals;

  /// Measured narration pace at speed 1.0, keyed by primary language subtag.
  /// Romanian words are longer than English ones, so one figure for both
  /// puts every estimate for one of the two languages out.
  final Map<String, double> wordsPerMinute;

  const PlaybackSettings({
    this.skipWords = 50,
    this.paragraphPauseMs = 0,
    this.autoRewind = true,
    this.dialoguePitch = 1.0,
    this.sleepFade = true,
    this.shakeToReset = true,
    this.skipFootnotes = true,
    this.skipUrls = true,
    this.skipPageFurniture = true,
    this.expandAbbreviations = true,
    this.romanNumerals = true,
    this.wordsPerMinute = const {},
  });

  static const String keySkipWords = 'skip_words';
  static const String keyParagraphPause = 'paragraph_pause_ms';
  static const String keyAutoRewind = 'auto_rewind';
  static const String keyDialoguePitch = 'dialogue_pitch';
  static const String keySleepFade = 'sleep_fade';
  static const String keyShakeToReset = 'shake_reset';
  static const String keySkipFootnotes = 'skip_footnotes';
  static const String keySkipUrls = 'skip_urls';
  static const String keySkipPageFurniture = 'skip_page_furniture';
  static const String keyExpandAbbreviations = 'expand_abbreviations';
  static const String keyRomanNumerals = 'roman_numerals';
  static const String wordsPerMinutePrefix = 'wpm.';

  static const List<int> skipWordOptions = [25, 50, 75, 150];
  static const List<int> paragraphPauseOptions = [0, 300, 600, 1000];

  bool get dialogueVoiceEnabled => dialoguePitch != 1.0;

  /// Unknown or malformed values fall back to the default instead of
  /// throwing: the rows may have been written by a newer build.
  factory PlaybackSettings.fromMap(Map<String, String> map) {
    const defaults = PlaybackSettings();

    final pace = <String, double>{};
    map.forEach((key, value) {
      if (!key.startsWith(wordsPerMinutePrefix)) return;
      final parsed = double.tryParse(value);
      if (parsed != null && parsed > 0) {
        pace[key.substring(wordsPerMinutePrefix.length)] = parsed;
      }
    });

    return PlaybackSettings(
      skipWords: int.tryParse(map[keySkipWords] ?? '') ?? defaults.skipWords,
      paragraphPauseMs: int.tryParse(map[keyParagraphPause] ?? '') ??
          defaults.paragraphPauseMs,
      autoRewind: _bool(map[keyAutoRewind], defaults.autoRewind),
      dialoguePitch: double.tryParse(map[keyDialoguePitch] ?? '') ??
          defaults.dialoguePitch,
      sleepFade: _bool(map[keySleepFade], defaults.sleepFade),
      shakeToReset: _bool(map[keyShakeToReset], defaults.shakeToReset),
      skipFootnotes: _bool(map[keySkipFootnotes], defaults.skipFootnotes),
      skipUrls: _bool(map[keySkipUrls], defaults.skipUrls),
      skipPageFurniture:
          _bool(map[keySkipPageFurniture], defaults.skipPageFurniture),
      expandAbbreviations:
          _bool(map[keyExpandAbbreviations], defaults.expandAbbreviations),
      romanNumerals: _bool(map[keyRomanNumerals], defaults.romanNumerals),
      wordsPerMinute: pace,
    );
  }

  static bool _bool(String? value, bool fallback) {
    if (value == '1') return true;
    if (value == '0') return false;
    return fallback;
  }

  PlaybackSettings copyWith({
    int? skipWords,
    int? paragraphPauseMs,
    bool? autoRewind,
    double? dialoguePitch,
    bool? sleepFade,
    bool? shakeToReset,
    bool? skipFootnotes,
    bool? skipUrls,
    bool? skipPageFurniture,
    bool? expandAbbreviations,
    bool? romanNumerals,
    Map<String, double>? wordsPerMinute,
  }) {
    return PlaybackSettings(
      skipWords: skipWords ?? this.skipWords,
      paragraphPauseMs: paragraphPauseMs ?? this.paragraphPauseMs,
      autoRewind: autoRewind ?? this.autoRewind,
      dialoguePitch: dialoguePitch ?? this.dialoguePitch,
      sleepFade: sleepFade ?? this.sleepFade,
      shakeToReset: shakeToReset ?? this.shakeToReset,
      skipFootnotes: skipFootnotes ?? this.skipFootnotes,
      skipUrls: skipUrls ?? this.skipUrls,
      skipPageFurniture: skipPageFurniture ?? this.skipPageFurniture,
      expandAbbreviations: expandAbbreviations ?? this.expandAbbreviations,
      romanNumerals: romanNumerals ?? this.romanNumerals,
      wordsPerMinute: wordsPerMinute ?? this.wordsPerMinute,
    );
  }
}
