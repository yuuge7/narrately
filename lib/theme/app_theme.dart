import 'package:flutter/material.dart';

/// Android's system serif (Noto Serif on most phones). Used for titles only,
/// so a book's name reads like it is printed on a spine while everything the
/// user operates stays in the plain sans.
const String serifFamily = 'serif';

/// One of the colour schemes offered in Settings.
class AppPalette {
  final String key;
  final String name;
  final Color seed;

  const AppPalette(this.key, this.name, this.seed);
}

const List<AppPalette> appPalettes = [
  AppPalette('dusk', 'Dusk', Color(0xFF5B4BB7)),
  AppPalette('harbor', 'Harbor', Color(0xFF2F5DA8)),
  AppPalette('lagoon', 'Lagoon', Color(0xFF00696B)),
  AppPalette('moss', 'Moss', Color(0xFF3F6B2E)),
  AppPalette('ember', 'Ember', Color(0xFF9A4A16)),
  AppPalette('rosewood', 'Rosewood', Color(0xFF9C3B5C)),
  AppPalette('plum', 'Plum', Color(0xFF7A4B8C)),
];

/// Unknown keys, from a newer build or a hand-edited backup, get the default.
AppPalette paletteFor(String key) {
  for (final palette in appPalettes) {
    if (palette.key == key) return palette;
  }
  return appPalettes.first;
}

ColorScheme schemeFromSeed(
  Color seed,
  Brightness brightness, {
  bool pureBlack = false,
}) {
  final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  return pureBlack ? blackened(scheme) : scheme;
}

/// The dark scheme with true-black surfaces. Containers are pulled most of
/// the way to black too, but not all of it, so cards still read as cards.
ColorScheme blackened(ColorScheme scheme) {
  if (scheme.brightness != Brightness.dark) return scheme;
  Color darker(Color color) => Color.lerp(color, Colors.black, 0.55)!;
  return scheme.copyWith(
    surface: Colors.black,
    surfaceDim: Colors.black,
    surfaceContainerLowest: Colors.black,
    surfaceContainerLow: darker(scheme.surfaceContainerLow),
    surfaceContainer: darker(scheme.surfaceContainer),
    surfaceContainerHigh: darker(scheme.surfaceContainerHigh),
    surfaceContainerHighest: darker(scheme.surfaceContainerHighest),
  );
}

ThemeData buildAppTheme(ColorScheme scheme) {
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final text = base.textTheme;

  TextStyle? serif(TextStyle? style) =>
      style?.copyWith(fontFamily: serifFamily, fontWeight: FontWeight.w400);

  final textTheme = text.copyWith(
    displayLarge: serif(text.displayLarge),
    displayMedium: serif(text.displayMedium),
    displaySmall: serif(text.displaySmall),
    headlineLarge: serif(text.headlineLarge),
    headlineMedium: serif(text.headlineMedium),
    headlineSmall: serif(text.headlineSmall),
    titleLarge: serif(text.titleLarge),
  );

  return base.copyWith(
    textTheme: textTheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

/// Background of the player: the cover's colour at the top, settling into
/// the surface towards the controls.
LinearGradient playerBackground(ColorScheme scheme) {
  final light = scheme.brightness == Brightness.light;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color.lerp(scheme.surface, scheme.primaryContainer, light ? 0.7 : 0.45)!,
      Color.lerp(scheme.surface, scheme.secondaryContainer, light ? 0.35 : 0.2)!,
    ],
  );
}
