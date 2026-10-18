/// How the app looks, as opposed to how narration behaves.
///
/// Kept in the `settings` table, one row per key, like [PlaybackSettings].
class AppearanceSettings {
  /// Key of the colour scheme in `appPalettes`.
  final String palette;

  /// True black surfaces in the dark theme, for OLED screens.
  final bool pureBlack;

  /// Tint the player with colours taken from the book's cover.
  final bool coverColors;

  /// Show the text being read in the player instead of the cover.
  final bool readAlong;

  /// Show the library as a grid of covers instead of a list.
  final bool libraryGrid;

  const AppearanceSettings({
    this.palette = 'dusk',
    this.pureBlack = false,
    this.coverColors = true,
    this.readAlong = false,
    this.libraryGrid = false,
  });

  static const String keyPalette = 'appearance.palette';
  static const String keyPureBlack = 'appearance.pure_black';
  static const String keyCoverColors = 'appearance.cover_colors';
  static const String keyReadAlong = 'player.read_along';
  static const String keyLibraryGrid = 'library.grid';

  factory AppearanceSettings.fromMap(Map<String, String> map) {
    const defaults = AppearanceSettings();
    final palette = map[keyPalette];
    return AppearanceSettings(
      palette: palette == null || palette.isEmpty ? defaults.palette : palette,
      pureBlack: _bool(map[keyPureBlack], defaults.pureBlack),
      coverColors: _bool(map[keyCoverColors], defaults.coverColors),
      readAlong: _bool(map[keyReadAlong], defaults.readAlong),
      libraryGrid: _bool(map[keyLibraryGrid], defaults.libraryGrid),
    );
  }

  static bool _bool(String? value, bool fallback) {
    if (value == '1') return true;
    if (value == '0') return false;
    return fallback;
  }

  AppearanceSettings copyWith({
    String? palette,
    bool? pureBlack,
    bool? coverColors,
    bool? readAlong,
    bool? libraryGrid,
  }) {
    return AppearanceSettings(
      palette: palette ?? this.palette,
      pureBlack: pureBlack ?? this.pureBlack,
      coverColors: coverColors ?? this.coverColors,
      readAlong: readAlong ?? this.readAlong,
      libraryGrid: libraryGrid ?? this.libraryGrid,
    );
  }
}
