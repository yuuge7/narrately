import 'dart:io';

import 'package:flutter/material.dart';

import '../models/book.dart';
import '../theme/app_theme.dart';
import '../theme/shapes.dart';

/// A book's cover, or a generated one for books that have none.
///
/// PDFs and text files rarely carry a cover, and a grey book icon on half
/// the library made every one of them look the same. The generated cover
/// takes a colour from the title and sets its first letter large, so each
/// book is recognisable at a glance.
class CoverArt extends StatelessWidget {
  final Book book;
  final double radius;

  /// Width in physical pixels to decode the image at. Thumbnails pass a
  /// small value so a long list does not hold full-size covers in memory.
  final int? decodeWidth;

  const CoverArt({
    super.key,
    required this.book,
    this.radius = 16,
    this.decodeWidth,
  });

  @override
  Widget build(BuildContext context) {
    final placeholder = GeneratedCover(title: book.title);
    final path = book.coverImagePath;

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: path == null
          ? placeholder
          // The file can be missing: covers live in the app's storage, which
          // a restored backup does not bring with it.
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: decodeWidth,
              gaplessPlayback: true,
              // Fades in rather than popping in once decoded; a cover that
              // was already decoded shows at once.
              frameBuilder: (context, child, frame, synchronous) {
                if (synchronous) return child;
                return AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  child: child,
                );
              },
              errorBuilder: (context, error, stackTrace) => placeholder,
            ),
    );
  }
}

class GeneratedCover extends StatelessWidget {
  final String title;

  const GeneratedCover({super.key, required this.title});

  static final Map<(int, Brightness), ColorScheme> _schemes = {};

  /// A stable index for [title]. String.hashCode is not guaranteed to stay
  /// the same between runs, and a book changing colour would be jarring.
  static int _seedIndex(String title) {
    var hash = 0;
    for (final unit in title.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash % appPalettes.length;
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final index = _seedIndex(title);
    final scheme = _schemes.putIfAbsent(
      (index, brightness),
      () => ColorScheme.fromSeed(
        seedColor: appPalettes[index].seed,
        brightness: brightness,
      ),
    );

    final trimmed = title.trim();
    final letter = trimmed.isEmpty
        ? '?'
        : trimmed.characters.first.toUpperCase();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 120.0;
        final showTitle = width >= 110;

        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [scheme.primaryContainer, scheme.tertiaryContainer],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Container(
                  width: width * 0.62,
                  height: width * 0.62,
                  decoration: ShapeDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    shape: softCookieShape,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    letter,
                    style: TextStyle(
                      fontFamily: serifFamily,
                      fontSize: width * 0.34,
                      height: 1,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
              if (showTitle)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12,
                  child: Text(
                    trimmed,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: serifFamily,
                      fontSize: (width * 0.075).clamp(11.0, 18.0),
                      color: scheme.onPrimaryContainer.withValues(alpha: 0.8),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
