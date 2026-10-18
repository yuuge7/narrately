import 'package:flutter/material.dart';

import '../models/book.dart';
import '../services/listening_estimate.dart';
import '../services/reading_progress.dart';
import '../theme/app_theme.dart';
import 'cover_art.dart';
import 'expressive.dart';

/// What the time line under a book says: how much is left, how long the
/// whole book is, or that it is done.
String bookTimeLabel(Book book, BookProgress progress, double wordsPerMinute) {
  if (progress.finished) return 'Finished';
  final words = totalWords(book);
  if (!progress.started) {
    return formatDuration(
      durationForWords(words, wordsPerMinute: wordsPerMinute, speed: 1),
    );
  }
  final left = durationForWords(
    (words * (1 - progress.fraction)).round(),
    wordsPerMinute: wordsPerMinute,
    speed: 1,
  );
  return '${formatDuration(left)} left';
}

/// Corner radii for one row of a grouped list: generous on the outside of
/// the group, tight between rows, so the rows read as one block.
BorderRadius groupedRadius(int index, int count) {
  const outer = Radius.circular(24);
  const inner = Radius.circular(6);
  return BorderRadius.vertical(
    top: index == 0 ? outer : inner,
    bottom: index == count - 1 ? outer : inner,
  );
}

/// One book in the library list.
class BookTile extends StatelessWidget {
  final Book book;
  final BookProgress progress;
  final double wordsPerMinute;
  final BorderRadius borderRadius;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const BookTile({
    super.key,
    required this.book,
    required this.progress,
    required this.wordsPerMinute,
    required this.borderRadius,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final timeStyle = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Material(
      color: scheme.surfaceContainer,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: 72,
                child: CoverArt(book: book, radius: 12, decodeWidth: 216),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: serifFamily,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      book.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: serifFamily,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (progress.started && !progress.finished) ...[
                          Expanded(child: ProgressLine(value: progress.fraction)),
                          const SizedBox(width: 12),
                        ] else if (progress.finished) ...[
                          Icon(Icons.task_alt_rounded,
                              size: 16, color: scheme.primary),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          bookTimeLabel(book, progress, wordsPerMinute),
                          style: timeStyle,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
