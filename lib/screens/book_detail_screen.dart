import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/book.dart';
import '../widgets/chapter_list_item.dart';
import '../providers/player_provider.dart';
import '../providers/database_provider.dart';
import 'player_screen.dart';
import '../providers/epub_providers.dart';
import '../providers/library_progress_provider.dart';
import '../providers/listening_totals_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/stats_provider.dart';
import '../services/listening_estimate.dart';
import '../services/reading_progress.dart';
import '../services/voice_matcher.dart';
import '../widgets/shelf_sheet.dart';
import 'book_search_screen.dart';
import 'bookmarks_screen.dart';
import 'edit_book_screen.dart';

enum _BookMenu { edit, shelves, delete }

class BookDetailScreen extends ConsumerWidget {
  /// The book as it was when the screen was opened. [build] swaps in the
  /// current one from the library, so an edit shows up without reopening.
  final Book _opened;

  const BookDetailScreen({
    super.key,
    required Book book,
  }) : _opened = book;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(
          libraryProvider.select((state) {
            for (final candidate in state.books) {
              if (candidate.id == _opened.id) return candidate;
            }
            return null;
          }),
        ) ??
        _opened;

    // Narration pace for this book's language, at the speed it is played at.
    final pace = wordsPerMinuteFor(
          ref.watch(settingsProvider.select((s) => s.wordsPerMinute)),
          primaryLanguageCode(book.language),
        ) *
        (book.playbackSpeed ??
            ref.watch(statsProvider).stats?.preferredSpeed ??
            1.0);

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 340,
            pinned: true,
            actions: [
              IconButton(
                icon: const Icon(Icons.search),
                tooltip: 'Search in book',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => BookSearchScreen(book: book),
                    ),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.bookmarks_rounded),
                tooltip: 'Bookmarks',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => BookmarksScreen(book: book)),
                  );
                },
              ),
              PopupMenuButton<_BookMenu>(
                tooltip: 'More',
                onSelected: (item) {
                  switch (item) {
                    case _BookMenu.edit:
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => EditBookScreen(book: book),
                        ),
                      );
                    case _BookMenu.shelves:
                      showShelfSheet(context, book);
                    case _BookMenu.delete:
                      _deleteBook(context, ref, book);
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: _BookMenu.edit,
                    child: ListTile(
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Edit details'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: _BookMenu.shelves,
                    child: ListTile(
                      leading: Icon(Icons.collections_bookmark_outlined),
                      title: Text('Shelves'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: _BookMenu.delete,
                    child: ListTile(
                      leading: Icon(Icons.delete_outline_rounded),
                      title: Text('Delete book'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              background: _buildCoverBackground(context, book),
            ),
          ),
          SliverToBoxAdapter(
            child: _buildBookInfo(context, ref, book, pace),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(left: 24.0, right: 24.0, top: 16.0, bottom: 8.0),
              child: Text(
                'Chapters',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final chapter = book.chapters[index];
                return ChapterListItem(
                  chapter: chapter,
                  wordsPerMinute: pace,
                  onTap: () async {
                    final db = ref.read(databaseServiceProvider);
                    final playbackState = await db.getPlaybackState(book.id);
                    
                    int startChunkIndex = 0;
                    int? startCharOffset;
                    int? savedAtMs;
                    if (playbackState != null && playbackState['last_chapter_id'] == chapter.id) {
                      startChunkIndex = playbackState['last_position_words'] as int? ?? 0;
                      startCharOffset = playbackState['last_position_chars'] as int?;
                      savedAtMs = playbackState['updated_at'] as int?;
                    }

                    // Check if it's already the current chapter to avoid forcing a restart if we just want to open the screen
                    final currentPlayerChapter = ref.read(playerProvider).currentChapter;
                    final isSameChapter = currentPlayerChapter?.id == chapter.id;

                    await ref.read(playerProvider.notifier).playChapter(
                      chapter,
                      startingChunkIndex: startChunkIndex,
                      startingCharOffset: startCharOffset,
                      forceRestart: !isSameChapter, // Only force restart if it's a different chapter
                      autoPlay: false,
                      savedAtMs: savedAtMs,
                    );
                    
                    if (context.mounted) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const PlayerScreen(),
                          fullscreenDialog: true,
                        ),
                      );
                    }
                  },
                );
              },
              childCount: book.chapters.length,
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 120)), // Padding for FAB
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _startListening(context, ref, book),
        icon: const Icon(Icons.play_arrow_rounded, size: 28),
        label: const Text('START LISTENING', style: TextStyle(fontWeight: FontWeight.bold)),
        elevation: 4,
      ),
    );
  }

  Widget _buildCoverBackground(BuildContext context, Book book) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (book.coverImagePath != null) ...[
          Image.file(
            File(book.coverImagePath!),
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
          ),
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.7),
            ),
          ),
        ] else ...[
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Theme.of(context).colorScheme.primaryContainer,
                  Theme.of(context).colorScheme.surface,
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
        ],
        Center(
          child: Padding(
            padding: const EdgeInsets.only(top: kToolbarHeight),
            child: Container(
              width: 150,
              height: 225,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 20, offset: Offset(0, 10)),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: book.coverImagePath != null
                  ? Image.file(
                      File(book.coverImagePath!),
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) =>
                          _coverPlaceholder(context),
                    )
                  : _coverPlaceholder(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _coverPlaceholder(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Icon(
        Icons.menu_book_rounded,
        size: 64,
        color: Theme.of(context).colorScheme.onSecondaryContainer,
      ),
    );
  }

  String _infoLine(Book book, BookProgress progress) {
    final chapters = '${book.chapterCount} chapters';
    if (progress.finished) return '$chapters · finished';
    if (progress.started) {
      return '$chapters · ${(progress.fraction * 100).round()}% read';
    }
    return chapters;
  }

  /// How long the book is, how much of it is left, how long has been spent
  /// on it, and when it will be done at the pace of the last week.
  List<String> _timeLines(
    WidgetRef ref,
    Book book,
    BookProgress progress,
    double pace,
  ) {
    final words = totalWords(book);
    if (words == 0) return const [];

    final whole = durationForWords(words, wordsPerMinute: pace, speed: 1.0);
    final left = durationForWords(
      (words * (1 - progress.fraction)).round(),
      wordsPerMinute: pace,
      speed: 1.0,
    );

    final lines = <String>[];
    if (!progress.started) {
      lines.add('${formatDuration(whole)} of listening');
    } else if (!progress.finished) {
      lines.add('${formatDuration(left)} left of ${formatDuration(whole)}');

      final stats = ref.watch(statsProvider);
      final recent = stats.summary.recentDailySeconds;
      // With no recent listening to go on, the daily goal is the pace the
      // listener has said they are aiming for.
      final daily = recent ?? stats.stats?.dailyGoalSeconds ?? 0;
      final days = daysToFinish(left, daily);
      if (days != null && days > 0) {
        final basis = recent != null ? 'at your recent pace' : 'at your daily goal';
        lines.add(days == 1 ? 'Done tomorrow $basis' : 'Done in $days days $basis');
      }
    }

    final listened = ref.watch(bookListenTotalsProvider).value?[book.id] ?? 0;
    if (listened >= 60) {
      lines.add('${formatDuration(Duration(seconds: listened))} listened so far');
    }

    return lines;
  }

  Widget _buildBookInfo(
    BuildContext context,
    WidgetRef ref,
    Book book,
    double pace,
  ) {
    final progress =
        ref.watch(libraryProgressProvider).value?[book.id] ?? BookProgress.none;
    final timeLines = _timeLines(ref, book, progress, pace);

    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        children: [
          Text(
            book.title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            book.author,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              _infoLine(book, progress),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          for (final line in timeLines) ...[
            const SizedBox(height: 6),
            Text(
              line,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
          if (progress.started) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress.fraction,
                minHeight: 6,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _deleteBook(BuildContext context, WidgetRef ref, Book book) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Book'),
        content: const Text('Are you sure you want to delete this book? This cannot be undone.'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            child: Text('Delete', style: TextStyle(color: Theme.of(context).colorScheme.onError)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      ref.read(libraryProvider.notifier).deleteBook(book.id);
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _startListening(
    BuildContext context,
    WidgetRef ref,
    Book book,
  ) async {
    if (book.chapters.isEmpty) return;
    
    final db = ref.read(databaseServiceProvider);
    final playbackState = await db.getPlaybackState(book.id);
    
    var chapterToPlay = book.chapters.first;
    int chunkIndex = 0;
    int? charOffset;
    int? savedAtMs;

    if (playbackState != null) {
      final lastChapterId = playbackState['last_chapter_id'] as String?;
      final lastChunkIndex = playbackState['last_position_words'] as int?;

      if (lastChapterId != null) {
        try {
          chapterToPlay = book.chapters.firstWhere((c) => c.id == lastChapterId);
          chunkIndex = lastChunkIndex ?? 0;
          charOffset = playbackState['last_position_chars'] as int?;
          savedAtMs = playbackState['updated_at'] as int?;
        } catch (_) {
          // ignore if not found
        }
      }
    }

    ref.read(playerProvider.notifier).playChapter(
          chapterToPlay,
          startingChunkIndex: chunkIndex,
          startingCharOffset: charOffset,
          savedAtMs: savedAtMs,
        );
    if (context.mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const PlayerScreen(),
          fullscreenDialog: true,
        ),
      );
    }
  }
}
