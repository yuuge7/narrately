import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// The voices in the engine's list that have both a name and a locale. One
/// entry missing either is left out rather than costing the whole list.
List<Map<String, String>> voicesFromEngine(List<Object?> voices) {
  return [
    for (final voice in voices)
      if (voice case {'name': final String name, 'locale': final String locale})
        {'name': name, 'locale': locale},
  ];
}

/// What to tell the listener when the engine could not speak. [error] is the
/// engine's own message, which ends in one of Android's error codes.
String speechErrorMessage(Object? error) {
  final code = RegExp(r'-\s*(-\d+)\s*$').firstMatch('$error')?.group(1);
  return switch (code) {
    // ERROR_NETWORK, ERROR_NETWORK_TIMEOUT.
    '-6' || '-7' => 'This voice needs the internet. Pick another voice to go '
        'on listening offline.',
    // ERROR_NOT_INSTALLED_YET.
    '-9' => 'This voice is not fully downloaded yet. Pick another one, or '
        'finish the download in Android\'s text-to-speech settings.',
    _ => 'The speech engine could not read this. Try another voice, or check '
        'Android\'s text-to-speech settings.',
  };
}

class TtsService {
  final FlutterTts _flutterTts = FlutterTts();

  TtsService() {
    _initTts();
  }

  void _initTts() {
    // We can handle platform specific initializations if any,
    // though for simple usage on Android, it's mostly ready.
  }

  /// Called when the engine begins an utterance.
  void setStartHandler(VoidCallback handler) {
    _flutterTts.setStartHandler(handler);
  }

  void setCompletionHandler(VoidCallback handler) {
    _flutterTts.setCompletionHandler(handler);
  }

  void setErrorHandler(void Function(dynamic message) handler) {
    _flutterTts.setErrorHandler(handler);
  }

  /// Reports the word the engine is speaking, as offsets into the text passed
  /// to [speak]. Android only fires this from API 26 on, so a device below
  /// that simply never highlights a word.
  void setProgressHandler(
    void Function(String text, int start, int end, String word) handler,
  ) {
    _flutterTts.setProgressHandler(handler);
  }

  Future<void> speak(String text) async {
    if (text.isNotEmpty) {
      await _flutterTts.speak(text);
    }
  }

  Future<void> stop() async {
    await _flutterTts.stop();
  }

  Future<void> setSpeechRate(double rate) async {
    await _flutterTts.setSpeechRate(rate * 0.5);
  }

  Future<void> setPitch(double pitch) async {
    await _flutterTts.setPitch(pitch);
  }

  /// 0.0 to 1.0. Takes effect from the next utterance; the engine cannot
  /// change the volume of one it is already speaking.
  Future<void> setVolume(double volume) async {
    await _flutterTts.setVolume(volume);
  }

  Future<List<Map<String, String>>> getVoices() async {
    final voices = await _flutterTts.getVoices;
    if (voices is! List) return [];
    return voicesFromEngine(voices);
  }

  /// False when the engine has no such voice, and so carries on with the one
  /// it had. That happens to a saved voice after it was uninstalled, or after
  /// a backup was restored on another phone.
  Future<bool> setVoice(Map<String, String> voice) async {
    return await _flutterTts.setVoice(voice) != 0;
  }
}
