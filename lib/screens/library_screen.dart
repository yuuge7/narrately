import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../models/shelf.dart';
import '../models/user_stats.dart';
import '../providers/epub_providers.dart';
import '../providers/library_progress_provider.dart';
import '../providers/shelf_provider.dart';
import '../providers/stats_provider.dart';
import '../services/library_sort.dart';
import '../services/reading_progress.dart';
import '../widgets/book_card.dart';
import '../widgets/error_banner.dart';
import '../widgets/shelf_sheet.dart';
import 'book_detail_screen.dart';

enum _ImportSource { files, folder }

enum _ShelfAction { rename, delete }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _searching = false;
  String _query = '';

  /// The shelf the grid is narrowed to, or null for the whole library.
  String? _shelfId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchController.clear();
        _query = '';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryProvider);
    final statsState = ref.watch(statsProvider);
    final sort = librarySortFromKey(statsState.stats?.librarySort);
    final progress = ref.watch(libraryProgressProvider).value ?? const {};
    final shelves = ref.watch(shelfProvider);

    // The selected shelf can be deleted from under the filter.
    final shelfId =
        shelves.shelves.any((shelf) => shelf.id == _shelfId) ? _shelfId : null;

    ref.listen(statsProvider, (previous, next) {
      if (previous?.stats?.goalReachedToday == false &&
          next.stats?.goalReachedToday == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('🎉 Congratulations! You reached your daily listening goal!'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });

    // An import that worked is not an error, so it gets a snack bar rather
    // than the red banner.
    ref.listen(libraryProvider, (previous, next) {
      final notice = next.noticeMessage;
      if (notice == null || notice == previous?.noticeMessage) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(notice), behavior: SnackBarBehavior.floating),
      );
      ref.read(libraryProvider.notifier).dismissNotice();
    });

    final onShelf = shelfId == null
        ? state.books
        : state.books
            .where((book) => shelves.booksOn(shelfId).contains(book.id))
            .toList();
    final visible = sortBooks(searchBooks(onShelf, _query), sort, progress);

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search your library',
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _query = value),
              )
            : const Text('Narrately'),
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.close : Icons.search),
            tooltip: _searching ? 'Close search' : 'Search',
            onPressed: _toggleSearch,
          ),
          if (!_searching) ...[
            _SortButton(current: sort),
            PopupMenuButton<_ImportSource>(
              icon: const Icon(Icons.add),
              tooltip: 'Import Books',
              enabled: !state.isImporting,
              onSelected: (source) {
                switch (source) {
                  case _ImportSource.files:
                    ref.read(libraryProvider.notifier).importBooks();
                  case _ImportSource.folder:
                    _importFolder();
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: _ImportSource.files,
                  child: ListTile(
                    leading: Icon(Icons.description_outlined),
                    title: Text('Choose files'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: _ImportSource.folder,
                  child: ListTile(
                    leading: Icon(Icons.folder_outlined),
                    title: Text('Import a folder'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          if (!statsState.isLoading && statsState.stats != null)
            _buildStatsHeader(context, statsState.stats!),
          if (state.errorMessage != null)
            ErrorBanner(
              message: state.errorMessage!,
              onDismiss: () => ref.read(libraryProvider.notifier).dismissError(),
            ),
          if (state.isImporting) ...[
            const LinearProgressIndicator(),
            if (state.importStatus != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        state.importStatus!,
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (shelves.shelves.isNotEmpty && state.books.isNotEmpty)
            _ShelfBar(
              shelves: shelves.shelves,
              selected: shelfId,
              onSelected: (id) => setState(() => _shelfId = id),
              onLongPress: _manageShelf,
            ),
          if (state.isLoading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else
            Expanded(
              child: state.books.isEmpty
                  ? _buildEmptyState(context, state.isImporting)
                  : visible.isEmpty
                      ? _buildNoMatches(context, onShelf.isEmpty)
                      : _buildGrid(context, visible, progress),
            ),
        ],
      ),
      floatingActionButton:
          state.books.isEmpty && !state.isImporting && !state.isLoading
              ? FloatingActionButton.extended(
                  onPressed: () =>
                      ref.read(libraryProvider.notifier).importBooks(),
                  icon: const Icon(Icons.add),
                  label: const Text('Import Books'),
                )
              : null,
    );
  }

  Widget _buildStatsHeader(BuildContext context, UserStats stats) {
    final goalSeconds = stats.dailyGoalSeconds;
    final progress = goalSeconds > 0
        ? (stats.secondsListenedToday / goalSeconds).clamp(0.0, 1.0)
        : 0.0;
    final minsListened = stats.secondsListenedToday ~/ 60;
    final minsGoal = goalSeconds ~/ 60;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withAlpha(128),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Icon(Icons.local_fire_department, color: Colors.orange),
              const SizedBox(width: 8),
              Text(
                '${stats.currentStreak} Day Streak',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          Row(
            children: [
              Text('$minsListened / $minsGoal mins'),
              const SizedBox(width: 12),
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  value: progress,
                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                  color: stats.goalReachedToday ? Colors.green : Theme.of(context).colorScheme.primary,
                  strokeWidth: 3,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, bool isImporting) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.library_books,
              size: 64,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              'Your library is empty',
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              isImporting
                  ? 'Importing and parsing your books...'
                  : 'Tap the + button to import EPUB, PDF or text files from '
                      'your device. You can pick several at once, or a whole '
                      'folder.',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  /// Walking a folder needs a permission that picking files does not, so the
  /// reason is explained before Android's settings page is opened.
  Future<void> _importFolder() async {
    final notifier = ref.read(libraryProvider.notifier);

    if (!await notifier.hasFolderAccess()) {
      if (!mounted) return;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Allow access to files'),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          content: const Text(
            'To find the books in a folder, Narrately needs Android\'s '
            '“All files access”. It is used only to read the book files in '
            'the folder you choose; nothing leaves your phone.\n\n'
            'Without it you can still import books with “Choose files”.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Open settings'),
            ),
          ],
        ),
      );
      if (proceed != true) return;

      if (!await notifier.requestFolderAccess()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Access was not granted, so no folder was imported.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    await notifier.importFolder();
  }

  Future<void> _manageShelf(Shelf shelf) async {
    final action = await showModalBottomSheet<_ShelfAction>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                shelf.name,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () => Navigator.of(ctx).pop(_ShelfAction.rename),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete shelf'),
              subtitle: const Text('The books on it stay in your library.'),
              onTap: () => Navigator.of(ctx).pop(_ShelfAction.delete),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    final notifier = ref.read(shelfProvider.notifier);
    switch (action) {
      case _ShelfAction.rename:
        final name = await askShelfName(
          context,
          title: 'Rename shelf',
          initial: shelf.name,
        );
        if (name != null) await notifier.rename(shelf.id, name);
      case _ShelfAction.delete:
        await notifier.delete(shelf.id);
    }
  }

  Widget _buildNoMatches(BuildContext context, bool shelfIsEmpty) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Text(
          shelfIsEmpty
              ? 'Nothing on this shelf yet. Press and hold a book to add it.'
              : 'No book matches "$_query".',
          style: Theme.of(context).textTheme.bodyLarge,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildGrid(
    BuildContext context,
    List<Book> books,
    Map<String, BookProgress> progress,
  ) {
    return GridView.builder(
      padding: const EdgeInsets.all(16.0),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 0.65,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
      ),
      itemCount: books.length,
      itemBuilder: (context, index) {
        final book = books[index];
        return BookCard(
          book: book,
          progress: progress[book.id] ?? BookProgress.none,
          onLongPress: () => showShelfSheet(context, book),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => BookDetailScreen(book: book),
              ),
            );
          },
        );
      },
    );
  }
}

/// One chip for the whole library and one for each shelf.
class _ShelfBar extends StatelessWidget {
  final List<Shelf> shelves;
  final String? selected;
  final ValueChanged<String?> onSelected;
  final ValueChanged<Shelf> onLongPress;

  const _ShelfBar({
    required this.shelves,
    required this.selected,
    required this.onSelected,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        children: [
          ChoiceChip(
            label: const Text('All'),
            selected: selected == null,
            onSelected: (_) => onSelected(null),
          ),
          for (final shelf in shelves) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onLongPress: () => onLongPress(shelf),
              child: ChoiceChip(
                label: Text(shelf.name),
                selected: selected == shelf.id,
                onSelected: (_) => onSelected(shelf.id),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SortButton extends ConsumerWidget {
  final LibrarySort current;

  const _SortButton({required this.current});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<LibrarySort>(
      icon: const Icon(Icons.sort),
      tooltip: 'Sort',
      initialValue: current,
      onSelected: (sort) => ref
          .read(statsProvider.notifier)
          .setLibrarySort(librarySortKey(sort)),
      itemBuilder: (context) => [
        for (final sort in LibrarySort.values)
          PopupMenuItem(
            value: sort,
            child: Row(
              children: [
                Icon(
                  sort == current ? Icons.check : null,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Text(librarySortLabel(sort)),
              ],
            ),
          ),
      ],
    );
  }
}
