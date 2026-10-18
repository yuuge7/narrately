import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../models/shelf.dart';
import '../models/user_stats.dart';
import '../providers/appearance_provider.dart';
import '../providers/cover_scheme_provider.dart';
import '../providers/epub_providers.dart';
import '../providers/library_progress_provider.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/shelf_provider.dart';
import '../providers/stats_provider.dart';
import '../services/library_sort.dart';
import '../services/listening_estimate.dart';
import '../services/reading_progress.dart';
import '../services/time_labels.dart';
import '../services/voice_matcher.dart';
import '../theme/app_theme.dart';
import '../theme/shapes.dart';
import '../widgets/book_actions_sheet.dart';
import '../widgets/book_card.dart';
import '../widgets/book_tile.dart';
import '../widgets/cover_art.dart';
import '../widgets/error_banner.dart';
import '../widgets/expressive.dart';
import '../widgets/shelf_sheet.dart';
import 'import_review_screen.dart';
import 'open_book.dart';
import 'progress_screen.dart';
import 'settings_screen.dart';

enum _ImportSource { files, folder }

enum _ShelfAction { rename, delete }

/// The home screen: a greeting, the book being listened to, and the rest of
/// the library grouped by where the listener is in each.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';

  /// The shelf the library is narrowed to, or null for the whole library.
  String? _shelfId;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    _searchFocus.unfocus();
    setState(() => _query = '');
  }

  /// Narration pace for [book] at the speed it is played at.
  double _paceFor(Book book) {
    final measured = ref.watch(settingsProvider.select((s) => s.wordsPerMinute));
    final speed = book.playbackSpeed ??
        ref.watch(statsProvider.select((s) => s.stats?.preferredSpeed)) ??
        1.0;
    return wordsPerMinuteFor(measured, primaryLanguageCode(book.language)) *
        speed;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryProvider);
    final statsState = ref.watch(statsProvider);
    final sort = librarySortFromKey(statsState.stats?.librarySort);
    final progress = ref.watch(libraryProgressProvider).value ?? const {};
    final shelves = ref.watch(shelfProvider);
    final grid = ref.watch(appearanceProvider.select((a) => a.libraryGrid));
    final playingBookId =
        ref.watch(playerProvider.select((s) => s.currentChapter?.bookId));

    // The selected shelf can be deleted from under the filter.
    final shelfId =
        shelves.shelves.any((shelf) => shelf.id == _shelfId) ? _shelfId : null;

    ref.listen(statsProvider, (previous, next) {
      if (previous?.stats?.goalReachedToday == false &&
          next.stats?.goalReachedToday == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Daily goal reached. Nice listening.'),
          ),
        );
      }
    });

    // An import that worked is not an error, so it gets a snack bar rather
    // than the red banner.
    ref.listen(libraryProvider, (previous, next) {
      final notice = next.noticeMessage;
      if (notice == null || notice == previous?.noticeMessage) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice)));
      ref.read(libraryProvider.notifier).dismissNotice();
    });

    BookProgress progressOf(Book book) => progress[book.id] ?? BookProgress.none;

    final onShelf = shelfId == null
        ? state.books
        : state.books
            .where((book) => shelves.booksOn(shelfId).contains(book.id))
            .toList();

    // The book in the player, or else the one listened to most recently.
    Book? hero;
    for (final book in onShelf) {
      if (book.id == playingBookId) hero = book;
    }
    if (hero == null) {
      var latest = 0;
      for (final book in onShelf) {
        final p = progressOf(book);
        if (p.started && !p.finished && p.updatedAt > latest) {
          latest = p.updatedAt;
          hero = book;
        }
      }
    }

    final searching = _query.trim().isNotEmpty;
    final sorted = sortBooks(onShelf, sort, progress);
    final results = searching ? searchBooks(sorted, _query) : const <Book>[];
    final current = [
      for (final b in sorted)
        if (b.id != hero?.id && progressOf(b).started && !progressOf(b).finished) b,
    ];
    final notStarted = [
      for (final b in sorted)
        if (b.id != hero?.id && !progressOf(b).started) b,
    ];
    final finished = [
      for (final b in sorted)
        if (b.id != hero?.id && progressOf(b).finished) b,
    ];
    final inProgress = state.books
        .where((b) => progressOf(b).started && !progressOf(b).finished)
        .length;

    List<Widget> section(String title, List<Book> books) {
      if (books.isEmpty) return const [];
      return [
        SliverToBoxAdapter(child: SectionTitle(title, count: books.length)),
        grid
            ? _BookGrid(
                books: books,
                progressOf: progressOf,
                onOpen: _open,
                onMore: _more,
              )
            : _BookList(
                books: books,
                progressOf: progressOf,
                paceFor: _paceFor,
                onOpen: _open,
                onMore: _more,
              ),
      ];
    }

    final empty = state.books.isEmpty;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: _TopBar(
                controller: _searchController,
                focusNode: _searchFocus,
                query: _query,
                importing: state.isImporting,
                onChanged: (value) => setState(() => _query = value),
                onClear: _clearSearch,
                onViewOptions: _showViewOptions,
                onImport: _import,
                onSettings: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                ),
              ),
            ),
            if (!searching)
              SliverToBoxAdapter(
                child: _Greeting(
                  inProgress: inProgress,
                  stats: statsState.stats,
                  hasBooks: !empty,
                ),
              ),
            if (state.errorMessage != null)
              SliverToBoxAdapter(
                child: ErrorBanner(
                  message: state.errorMessage!,
                  onDismiss: () =>
                      ref.read(libraryProvider.notifier).dismissError(),
                ),
              ),
            if (state.isImporting)
              SliverToBoxAdapter(
                child: _ImportProgress(status: state.importStatus),
              ),
            if (state.isLoading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (empty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyLibrary(importing: state.isImporting),
              )
            else ...[
              if (shelves.shelves.isNotEmpty)
                SliverToBoxAdapter(
                  child: _ShelfBar(
                    shelves: shelves.shelves,
                    selected: shelfId,
                    onSelected: (id) => setState(() => _shelfId = id),
                    onLongPress: _manageShelf,
                  ),
                ),
              if (searching) ...[
                if (results.isEmpty)
                  SliverToBoxAdapter(child: _NoMatches(query: _query))
                else
                  ...section('Results', results),
              ] else ...[
                if (hero != null)
                  SliverToBoxAdapter(
                    child: _ContinueCard(
                      book: hero,
                      progress: progressOf(hero),
                      wordsPerMinute: _paceFor(hero),
                      onOpen: () => _open(hero!),
                      onMore: () => _more(hero!),
                    ),
                  ),
                if (onShelf.isEmpty)
                  const SliverToBoxAdapter(child: _EmptyShelf()),
                ...section('Current', current),
                ...section('Not started', notStarted),
                ...section('Finished', finished),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ],
        ),
      ),
      floatingActionButton: empty && !state.isImporting && !state.isLoading
          ? FloatingActionButton.extended(
              onPressed: () => _import(_ImportSource.files),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Import Books'),
            )
          : null,
    );
  }

  void _open(Book book) {
    _searchFocus.unfocus();
    openBookInPlayer(context, ref, book);
  }

  void _more(Book book) {
    final progress =
        ref.read(libraryProgressProvider).value?[book.id] ?? BookProgress.none;
    showBookActions(context, ref, book, progress);
  }

  Future<void> _import(_ImportSource source) async {
    final notifier = ref.read(libraryProvider.notifier);
    final List<String>? paths;
    switch (source) {
      case _ImportSource.files:
        paths = await notifier.pickBookFiles();
      case _ImportSource.folder:
        if (!await _ensureFolderAccess()) return;
        paths = await notifier.findBooksInFolder();
    }
    if (paths == null || paths.isEmpty || !mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ImportReviewScreen(
          paths: paths!,
          fromFolder: source == _ImportSource.folder,
        ),
      ),
    );
  }

  /// Walking a folder needs a permission that picking files does not, so the
  /// reason is explained before Android's settings page is opened.
  Future<bool> _ensureFolderAccess() async {
    final notifier = ref.read(libraryProvider.notifier);
    if (await notifier.hasFolderAccess()) return true;
    if (!mounted) return false;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.folder_open_rounded),
        title: const Text('Allow access to files'),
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
    if (proceed != true) return false;

    if (await notifier.requestFolderAccess()) return true;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Access was not granted, so no folder was imported.'),
        ),
      );
    }
    return false;
  }

  Future<void> _showViewOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => const _ViewOptionsSheet(),
    );
  }

  Future<void> _manageShelf(Shelf shelf) async {
    final action = await showModalBottomSheet<_ShelfAction>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                shelf.name,
                style: Theme.of(ctx).textTheme.titleLarge,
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
}

class _TopBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final bool importing;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onViewOptions;
  final ValueChanged<_ImportSource> onImport;
  final VoidCallback onSettings;

  const _TopBar({
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.importing,
    required this.onChanged,
    required this.onClear,
    required this.onViewOptions,
    required this.onImport,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 56,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search your library',
                  filled: true,
                  fillColor: scheme.surfaceContainerHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 16),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isEmpty
                      ? IconButton(
                          icon: const Icon(Icons.tune_rounded),
                          tooltip: 'Sort and view',
                          onPressed: onViewOptions,
                        )
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          tooltip: 'Clear search',
                          onPressed: onClear,
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          PopupMenuButton<_ImportSource>(
            icon: const Icon(Icons.add_rounded),
            tooltip: 'Add books',
            enabled: !importing,
            onSelected: onImport,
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
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: onSettings,
          ),
        ],
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  final int inProgress;
  final UserStats? stats;
  final bool hasBooks;

  const _Greeting({
    required this.inProgress,
    required this.stats,
    required this.hasBooks,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = !hasBooks
        ? 'Books you add are read aloud by your phone.'
        : inProgress == 0
            ? 'Pick a book to start listening'
            : inProgress == 1
                ? '1 book in progress'
                : '$inProgress books in progress';

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            greetingFor(DateTime.now()),
            style: theme.textTheme.displaySmall,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (stats != null) ...[
            const SizedBox(height: 16),
            _GoalChip(stats: stats!),
          ],
        ],
      ),
    );
  }
}

/// Today's listening against the goal, and the streak. Opens the progress
/// screen, where both are explained in full.
class _GoalChip extends StatelessWidget {
  final UserStats stats;

  const _GoalChip({required this.stats});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final goal = stats.dailyGoalSeconds;
    final value = goal > 0
        ? (stats.secondsListenedToday / goal).clamp(0.0, 1.0)
        : 0.0;
    final listened = stats.secondsListenedToday ~/ 60;
    final label = stats.goalReachedToday
        ? 'Goal reached today'
        : '$listened of ${goal ~/ 60} min today';
    final streak = stats.currentStreak;

    return Material(
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const ProgressScreen()),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  value: value,
                  strokeWidth: 3,
                  backgroundColor: scheme.secondaryContainer,
                  strokeCap: StrokeCap.round,
                ),
              ),
              const SizedBox(width: 10),
              Text(label, style: theme.textTheme.labelLarge),
              if (streak > 0) ...[
                Container(
                  width: 1,
                  height: 16,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: scheme.outlineVariant,
                ),
                Icon(
                  Icons.local_fire_department_rounded,
                  size: 18,
                  color: scheme.tertiary,
                ),
                const SizedBox(width: 4),
                Text(
                  streak == 1 ? '1 day' : '$streak days',
                  style: theme.textTheme.labelLarge,
                ),
              ],
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// The book being listened to, large, with its own colours and a play
/// button that starts it without leaving the library.
class _ContinueCard extends ConsumerWidget {
  final Book book;
  final BookProgress progress;
  final double wordsPerMinute;
  final VoidCallback onOpen;
  final VoidCallback onMore;

  const _ContinueCard({
    required this.book,
    required this.progress,
    required this.wordsPerMinute,
    required this.onOpen,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final base = Theme.of(context);
    final coverColors =
        ref.watch(appearanceProvider.select((a) => a.coverColors));
    final fromCover = coverColors
        ? ref
            .watch(coverSchemeProvider((book.coverImagePath, base.brightness)))
            .value
        : null;
    final scheme = fromCover ?? base.colorScheme;
    final playing = ref.watch(playerProvider
        .select((s) => s.isPlaying && s.currentChapter?.bookId == book.id));
    final text = base.textTheme;
    final percent = (progress.fraction * 100).floor();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Theme(
        data: base.copyWith(colorScheme: scheme),
        child: Material(
          borderRadius: BorderRadius.circular(32),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [scheme.primaryContainer, scheme.tertiaryContainer],
              ),
            ),
            child: InkWell(
              onTap: onOpen,
              onLongPress: onMore,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 104,
                          height: 104,
                          child: CoverArt(
                            book: book,
                            radius: 18,
                            decodeWidth: 312,
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                progress.started
                                    ? 'Continue listening'
                                    : 'Up next',
                                style: text.labelLarge?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                book.title,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: text.headlineSmall?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                book.author,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleMedium?.copyWith(
                                  fontFamily: serifFamily,
                                  color: scheme.onPrimaryContainer
                                      .withValues(alpha: 0.75),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ProgressLine(
                                value: progress.fraction,
                                height: 5,
                                trackColor:
                                    scheme.primary.withValues(alpha: 0.2),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Text(
                                    '$percent% of book',
                                    style: text.labelLarge?.copyWith(
                                      color: scheme.primary,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    bookTimeLabel(
                                      book,
                                      progress,
                                      wordsPerMinute,
                                    ),
                                    style: text.labelLarge?.copyWith(
                                      color: scheme.onPrimaryContainer,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        PlayPauseButton(
                          playing: playing,
                          size: 72,
                          onPressed: () => togglePlayback(ref, book),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BookList extends StatelessWidget {
  final List<Book> books;
  final BookProgress Function(Book) progressOf;
  final double Function(Book) paceFor;
  final ValueChanged<Book> onOpen;
  final ValueChanged<Book> onMore;

  const _BookList({
    required this.books,
    required this.progressOf,
    required this.paceFor,
    required this.onOpen,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverList.separated(
        itemCount: books.length,
        separatorBuilder: (context, index) => const SizedBox(height: 3),
        itemBuilder: (context, index) {
          final book = books[index];
          return BookTile(
            book: book,
            progress: progressOf(book),
            wordsPerMinute: paceFor(book),
            borderRadius: groupedRadius(index, books.length),
            onTap: () => onOpen(book),
            onLongPress: () => onMore(book),
          );
        },
      ),
    );
  }
}

class _BookGrid extends StatelessWidget {
  final List<Book> books;
  final BookProgress Function(Book) progressOf;
  final ValueChanged<Book> onOpen;
  final ValueChanged<Book> onMore;

  const _BookGrid({
    required this.books,
    required this.progressOf,
    required this.onOpen,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 200,
          childAspectRatio: 0.56,
          crossAxisSpacing: 8,
          mainAxisSpacing: 12,
        ),
        itemCount: books.length,
        itemBuilder: (context, index) {
          final book = books[index];
          return BookCard(
            book: book,
            progress: progressOf(book),
            onTap: () => onOpen(book),
            onLongPress: () => onMore(book),
          );
        },
      ),
    );
  }
}

class _ImportProgress extends StatelessWidget {
  final String? status;

  const _ImportProgress({required this.status});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: const LinearProgressIndicator(minHeight: 4),
          ),
          if (status != null) ...[
            const SizedBox(height: 8),
            Text(
              status!,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  final bool importing;

  const _EmptyLibrary({required this.importing});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ShapedIcon(
            icon: Icons.auto_stories_rounded,
            shape: cookieShape,
            background: scheme.primaryContainer,
            foreground: scheme.onPrimaryContainer,
            size: 112,
          ),
          const SizedBox(height: 24),
          Text(
            'Your library is empty',
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            importing
                ? 'Importing and reading your books…'
                : 'Add EPUB, PDF or text files from your phone, a few at a '
                    'time or a whole folder. Nothing leaves your device.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        'Nothing on this shelf yet. Press and hold a book to add it.',
        style: Theme.of(context).textTheme.bodyLarge,
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _NoMatches extends StatelessWidget {
  final String query;

  const _NoMatches({required this.query});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        'No title or author matches “${query.trim()}”.',
        style: Theme.of(context).textTheme.bodyLarge,
        textAlign: TextAlign.center,
      ),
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
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        children: [
          ChoiceChip(
            label: const Text('All books'),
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

class _ViewOptionsSheet extends ConsumerWidget {
  const _ViewOptionsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final currentSort = librarySortFromKey(
      ref.watch(statsProvider.select((s) => s.stats?.librarySort)),
    );
    final currentGrid =
        ref.watch(appearanceProvider.select((a) => a.libraryGrid));

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Show as', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.view_agenda_outlined),
                    label: Text('List'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.grid_view_rounded),
                    label: Text('Covers'),
                  ),
                ],
                selected: {currentGrid},
                onSelectionChanged: (value) => ref
                    .read(appearanceProvider.notifier)
                    .setLibraryGrid(value.first),
              ),
            ),
            const SizedBox(height: 24),
            Text('Sort by', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in LibrarySort.values)
                  ChoiceChip(
                    label: Text(librarySortLabel(option)),
                    selected: option == currentSort,
                    onSelected: (_) => ref
                        .read(statsProvider.notifier)
                        .setLibrarySort(librarySortKey(option)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
