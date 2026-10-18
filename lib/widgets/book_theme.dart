import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../providers/appearance_provider.dart';
import '../providers/cover_scheme_provider.dart';
import '../theme/app_theme.dart';

/// Gives [child] a theme built from [book]'s cover, so every screen about one
/// book carries that book's colours. Falls back to the app's own scheme when
/// cover colours are turned off or the book has no cover.
class BookTheme extends ConsumerStatefulWidget {
  final Book? book;
  final Widget child;

  const BookTheme({super.key, required this.book, required this.child});

  @override
  ConsumerState<BookTheme> createState() => _BookThemeState();
}

class _BookThemeState extends ConsumerState<BookTheme> {
  /// The theme built for the last scheme. Screens under this rebuild once a
  /// sentence, and building a whole theme each time would be wasted work.
  ColorScheme? _scheme;
  ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final appearance = ref.watch(appearanceProvider);
    final book = widget.book;

    ColorScheme? fromCover;
    if (appearance.coverColors && book != null) {
      fromCover = ref
          .watch(coverSchemeProvider((book.coverImagePath, base.brightness)))
          .value;
      if (fromCover != null && appearance.pureBlack) {
        fromCover = blackened(fromCover);
      }
    }
    final scheme = fromCover ?? base.colorScheme;

    if (!identical(scheme, _scheme) || _theme == null) {
      _scheme = scheme;
      _theme = fromCover == null ? base : buildAppTheme(scheme);
    }

    return AnimatedTheme(
      data: _theme!,
      duration: const Duration(milliseconds: 500),
      child: widget.child,
    );
  }
}
