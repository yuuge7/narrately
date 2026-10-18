import 'package:flutter/material.dart';

import '../models/book.dart';
import '../services/reading_progress.dart';
import '../theme/app_theme.dart';
import '../theme/shapes.dart';
import 'cover_art.dart';
import 'expressive.dart';

/// One book in the library grid: the cover, how far in, and the title.
class BookCard extends StatelessWidget {
  final Book book;
  final BookProgress progress;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const BookCard({
    super.key,
    required this.book,
    required this.onTap,
    this.onLongPress,
    this.progress = BookProgress.none,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverArt(book: book, radius: 18, decodeWidth: 400),
                  if (progress.finished)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: ShapedIcon(
                        icon: Icons.check_rounded,
                        shape: softCookieShape,
                        background: scheme.primary,
                        foreground: scheme.onPrimary,
                        size: 28,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (progress.started && !progress.finished) ...[
              ProgressLine(value: progress.fraction),
              const SizedBox(height: 6),
            ],
            Text(
              book.title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontFamily: serifFamily,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              book.author,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
