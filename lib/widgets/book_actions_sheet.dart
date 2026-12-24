import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../providers/epub_providers.dart';
import '../providers/player_provider.dart';
import '../screens/book_detail_screen.dart';
import '../screens/bookmarks_screen.dart';
import '../screens/edit_book_screen.dart';
import '../screens/open_book.dart';
import '../services/reading_progress.dart';
import 'cover_art.dart';
import 'shelf_sheet.dart';

enum _BookAction { play, details, bookmarks, shelves, edit, finished, restart, delete }

/// Everything that can be done to one book, from a long press in the library.
Future<void> showBookActions(
  BuildContext context,
  WidgetRef ref,
  Book book,
  BookProgress progress,
) async {
  final action = await showModalBottomSheet<_BookAction>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _BookActionsSheet(book: book, progress: progress),
  );
  if (action == null || !context.mounted) return;

  switch (action) {
    case _BookAction.play:
      await openBookInPlayer(context, ref, book, play: true);
    case _BookAction.details:
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => BookDetailScreen(book: book)),
      );
    case _BookAction.bookmarks:
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => BookmarksScreen(book: book)),
      );
    case _BookAction.shelves:
      await showShelfSheet(context, book);
    case _BookAction.edit:
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => EditBookScreen(book: book)),
      );
    case _BookAction.finished:
      await markFinished(ref, book);
    case _BookAction.restart:
      await startOver(ref, book);
    case _BookAction.delete:
      await confirmDeleteBook(context, ref, book);
  }
}

/// Asks before deleting, since a book's positions and bookmarks go with it.
/// Returns whether it was deleted, or null when the listener changed their
/// mind. The reason for a failure is in [LibraryState.errorMessage].
Future<bool?> confirmDeleteBook(
  BuildContext context,
  WidgetRef ref,
  Book book,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.delete_outline_rounded),
      title: Text('Delete “${book.title}”?'),
      content: const Text(
        'The book, its listening position and its bookmarks are removed '
        'from Narrately. The original file on your phone is not touched.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true) return null;
  // The player lets go first: it would read on from a book that is gone.
  await ref.read(playerProvider.notifier).closeBook(book.id);
  return ref.read(libraryProvider.notifier).deleteBook(book.id);
}

class _BookActionsSheet extends StatelessWidget {
  final Book book;
  final BookProgress progress;

  const _BookActionsSheet({required this.book, required this.progress});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget tile(_BookAction action, IconData icon, String label) {
      return ListTile(
        leading: Icon(icon),
        title: Text(label),
        onTap: () => Navigator.of(context).pop(action),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    height: 56,
                    child: CoverArt(book: book, radius: 12, decodeWidth: 168),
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
                          style: theme.textTheme.titleLarge,
                        ),
                        Text(
                          book.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(indent: 24, endIndent: 24),
            tile(
              _BookAction.play,
              Icons.play_arrow_rounded,
              progress.started && !progress.finished ? 'Resume' : 'Play',
            ),
            tile(_BookAction.details, Icons.info_outline_rounded,
                'Chapters and details'),
            tile(_BookAction.bookmarks, Icons.bookmarks_outlined,
                'Bookmarks and history'),
            tile(_BookAction.shelves, Icons.collections_bookmark_outlined,
                'Shelves'),
            tile(_BookAction.edit, Icons.edit_outlined, 'Edit title and cover'),
            if (!progress.finished)
              tile(_BookAction.finished, Icons.task_alt_rounded,
                  'Mark as finished'),
            if (progress.started)
              tile(_BookAction.restart, Icons.restart_alt_rounded,
                  'Start from the beginning'),
            ListTile(
              leading: Icon(
                Icons.delete_outline_rounded,
                color: theme.colorScheme.error,
              ),
              title: Text(
                'Delete',
                style: TextStyle(color: theme.colorScheme.error),
              ),
              onTap: () => Navigator.of(context).pop(_BookAction.delete),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
