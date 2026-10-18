import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The app's own platform channels, implemented in `MainActivity.kt`: the
/// home screen widget and the shake sensor.
///
/// Every call tolerates the native side being absent, as it is in tests and
/// on any platform other than Android. Both features are extras on top of
/// playback, so losing one must never interrupt it.
class PlatformBridge {
  static const MethodChannel _widget = MethodChannel('narrately/widget');
  static const EventChannel _shake = EventChannel('narrately/shake');

  const PlatformBridge();

  /// Redraws the home screen widget from [values].
  Future<void> updateWidget(Map<String, Object?> values) async {
    try {
      await _widget.invokeMethod<void>('update', values);
    } on MissingPluginException {
      // No native side: tests, or not Android.
    } on PlatformException catch (e) {
      debugPrint('Could not update the home screen widget: ${e.message}');
    }
  }

  /// Receives the widget's button presses ("toggle", "rewind", "forward"),
  /// and returns any press that arrived before the app was ready for it.
  Future<String?> listenForWidgetActions(
    Future<void> Function(String action) onAction,
  ) async {
    _widget.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments is String) {
        await onAction(call.arguments as String);
      }
    });
    try {
      return await _widget.invokeMethod<String>('ready');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('Home screen widget unavailable: ${e.message}');
      return null;
    }
  }

  /// One event per firm shake of the phone. Listening turns the sensor on,
  /// cancelling turns it off again.
  Stream<void> shakes() => _shake.receiveBroadcastStream().map((_) {});
}
