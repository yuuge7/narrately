import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/playback_settings.dart';
import 'database_provider.dart';

/// Narration settings, one row each in the `settings` table.
///
/// The state is updated before the write completes, so a switch flips the
/// moment it is tapped; the database only has to catch up.
class SettingsNotifier extends Notifier<PlaybackSettings> {
  @override
  PlaybackSettings build() {
    _load();
    return const PlaybackSettings();
  }

  Future<void> _load() async {
    final db = ref.read(databaseServiceProvider);
    final stored = await db.getSettings();
    if (!ref.mounted) return;
    state = PlaybackSettings.fromMap(stored);
  }

  Future<void> _save(String key, String value, PlaybackSettings next) async {
    state = next;
    await ref.read(databaseServiceProvider).setSetting(key, value);
  }

  static String _flag(bool value) => value ? '1' : '0';

  Future<void> setSkipWords(int words) => _save(
        PlaybackSettings.keySkipWords,
        '$words',
        state.copyWith(skipWords: words),
      );

  Future<void> setParagraphPause(int milliseconds) => _save(
        PlaybackSettings.keyParagraphPause,
        '$milliseconds',
        state.copyWith(paragraphPauseMs: milliseconds),
      );

  Future<void> setAutoRewind(bool enabled) => _save(
        PlaybackSettings.keyAutoRewind,
        _flag(enabled),
        state.copyWith(autoRewind: enabled),
      );

  Future<void> setDialoguePitch(double pitch) => _save(
        PlaybackSettings.keyDialoguePitch,
        '$pitch',
        state.copyWith(dialoguePitch: pitch),
      );

  Future<void> setSleepFade(bool enabled) => _save(
        PlaybackSettings.keySleepFade,
        _flag(enabled),
        state.copyWith(sleepFade: enabled),
      );

  Future<void> setShakeToReset(bool enabled) => _save(
        PlaybackSettings.keyShakeToReset,
        _flag(enabled),
        state.copyWith(shakeToReset: enabled),
      );

  Future<void> setSkipFootnotes(bool enabled) => _save(
        PlaybackSettings.keySkipFootnotes,
        _flag(enabled),
        state.copyWith(skipFootnotes: enabled),
      );

  Future<void> setSkipUrls(bool enabled) => _save(
        PlaybackSettings.keySkipUrls,
        _flag(enabled),
        state.copyWith(skipUrls: enabled),
      );

  Future<void> setSkipPageFurniture(bool enabled) => _save(
        PlaybackSettings.keySkipPageFurniture,
        _flag(enabled),
        state.copyWith(skipPageFurniture: enabled),
      );

  Future<void> setExpandAbbreviations(bool enabled) => _save(
        PlaybackSettings.keyExpandAbbreviations,
        _flag(enabled),
        state.copyWith(expandAbbreviations: enabled),
      );

  Future<void> setRomanNumerals(bool enabled) => _save(
        PlaybackSettings.keyRomanNumerals,
        _flag(enabled),
        state.copyWith(romanNumerals: enabled),
      );

  /// Records how fast the engine has been reading books in [language].
  Future<void> setMeasuredPace(String language, double wordsPerMinute) {
    return _save(
      '${PlaybackSettings.wordsPerMinutePrefix}$language',
      wordsPerMinute.toStringAsFixed(1),
      state.copyWith(
        wordsPerMinute: {...state.wordsPerMinute, language: wordsPerMinute},
      ),
    );
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, PlaybackSettings>(() {
  return SettingsNotifier();
});
