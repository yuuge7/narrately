import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/appearance.dart';
import 'database_provider.dart';

/// Colour scheme, black level and layout choices.
///
/// Like [SettingsNotifier], the state changes before the write lands, so a
/// swatch or switch responds the moment it is tapped.
class AppearanceNotifier extends Notifier<AppearanceSettings> {
  @override
  AppearanceSettings build() {
    _load();
    return const AppearanceSettings();
  }

  Future<void> _load() async {
    final stored = await ref.read(databaseServiceProvider).getSettings();
    if (!ref.mounted) return;
    state = AppearanceSettings.fromMap(stored);
  }

  Future<void> _save(String key, String value, AppearanceSettings next) async {
    state = next;
    await ref.read(databaseServiceProvider).setSetting(key, value);
  }

  static String _flag(bool value) => value ? '1' : '0';

  Future<void> setPalette(String key) => _save(
        AppearanceSettings.keyPalette,
        key,
        state.copyWith(palette: key),
      );

  Future<void> setPureBlack(bool enabled) => _save(
        AppearanceSettings.keyPureBlack,
        _flag(enabled),
        state.copyWith(pureBlack: enabled),
      );

  Future<void> setCoverColors(bool enabled) => _save(
        AppearanceSettings.keyCoverColors,
        _flag(enabled),
        state.copyWith(coverColors: enabled),
      );

  Future<void> setReadAlong(bool enabled) => _save(
        AppearanceSettings.keyReadAlong,
        _flag(enabled),
        state.copyWith(readAlong: enabled),
      );

  Future<void> setLibraryGrid(bool enabled) => _save(
        AppearanceSettings.keyLibraryGrid,
        _flag(enabled),
        state.copyWith(libraryGrid: enabled),
      );
}

final appearanceProvider =
    NotifierProvider<AppearanceNotifier, AppearanceSettings>(() {
  return AppearanceNotifier();
});
