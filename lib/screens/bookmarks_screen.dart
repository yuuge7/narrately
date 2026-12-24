import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../models/bookmark.dart';
import '../models/chapter.dart';
import '../models/playback_event.dart';
import '../providers/book_loader.dart';
import '../providers/bookmark_provider.dart';
import '../providers/library_progress_provider.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/stats_provider.dart';
import '../services/listening_estimate.dart';
import '../services/reading_progress.dart';
import '../services/text_chunker.dart';
import '../services/time_labels.dart';
import '../services/voice_matcher.dart';
import '../theme/app_theme.dart';
import '../theme/shapes.dart';
import '../widgets/book_theme.dart';
import '../widgets/expressive.dart';
import 'open_book.dart';

enum _Tab { bookmarks, history }

enum _Order { position, newest }

enum _BookmarkAction { edit, delete }

/// Bookmarks and listening history for one book.
class BookmarksScreen extends StatelessWidget {
  final Book book;

  /// True when opened from the player, which a jump then returns to. From
  /// anywhere else a jump opens the player.
  final bool fromPlayer;

  const BookmarksScreen({
    super.key,
    required this.book,
    this.fromPlayer = false,
  });

  // The book's theme wraps the whole screen, so the dialogs it opens are
  // built from a context that already carries the cover's colours.
  @override
  Widget build(BuildContext context) => BookTheme(
    book: book,
    child: _BookmarksView(book: book, fromPlayer: fromPlayer),
  );
}

class _BookmarksView extends ConsumerStatefulWidget {
  final Book book;
  final bool fromPlayer;

  const _BookmarksView({required this.book, required this.fromPlayer});

  @override
  ConsumerState<_BookmarksView> createState() => _BookmarksViewState();
}

class _BookmarksViewState extends ConsumerState<_BookmarksView> {
  _Tab _tab = _Tab.bookmarks;
  _Order _order = _Order.position;

  /// Null for every kind.
  BookmarkKind? _filter;

  Book get book => widget.book;

  Chapter? _chapter(String id) {
    for (final chapter in book.chapters) {
      if (chapter.id == id) return chapter;
    }
    return null;
  }

  /// Where a bookmark points. One saved before offsets were recorded only
  /// knows which sentence it was on.
  int _offsetOf(Bookmark bookmark) {
    final offset = bookmark.charOffset;
    if (offset != null) return offset;
    return _legacyOffsets.putIfAbsent(bookmark.id, () {
      final chapter = _chapter(bookmark.chapterId);
      final chunks = chunkWithOffsets(chapter?.textContent ?? '');
      if (chunks.isEmpty) return 0;
      return chunks[bookmark.chunkIndex.clamp(0, chunks.length - 1)].start;
    });
  }

  final Map<String, int> _legacyOffsets = {};

  /// Words a minute at the speed this book is played at. The player's own
  /// figure while it has the book, so the times here match its clock.
  double _pace() {
    final player = ref.watch(playerProvider);
    if (player.currentChapter?.bookId == book.id) {
      return ref.read(playerProvider.notifier).wordsPerMinute *
          player.playbackSpeed;
    }
    final measured = ref.watch(
      settingsProvider.select((s) => s.wordsPerMinute),
    );
    final speed =
        book.playbackSpeed ??
        ref.watch(statsProvider.select((s) => s.stats?.preferredSpeed)) ??
        1.0;
    return wordsPerMinuteFor(measured, primaryLanguageCode(book.language)) *
        speed;
  }

  /// "Ch. 3 · 12:40", the place a bookmark or event points at.
  String _placeLabel(Chapter chapter, int offset, double pace) {
    final length = chapter.textContent.length;
    final fraction = length == 0 ? 0.0 : (offset / length).clamp(0.0, 1.0);
    final into = durationForWords(
      (chapter.wordCount * fraction).round(),
      wordsPerMinute: pace,
      speed: 1,
    );
    return 'Ch. ${chapter.index + 1} · ${formatClock(into)}';
  }

  Future<void> _jump(Chapter chapter, int offset) async {
    final notifier = ref.read(playerProvider.notifier);
    if (widget.fromPlayer) {
      await notifier.jumpTo(chapter, offset);
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (!isLoadedInPlayer(ref.read, book)) {
      await notifier.playChapter(
        chapter,
        startingCharOffset: offset,
        forceRestart: true,
        autoPlay: false,
      );
    } else {
      await notifier.jumpTo(chapter, offset);
    }
    if (mounted) await Navigator.of(context).pushReplacement(playerRoute());
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = ref.watch(bookmarksProvider(book.id));
    final events = ref.watch(playbackEventsProvider(book.id));
    final player = ref.watch(playerProvider);
    final loaded = player.currentChapter?.bookId == book.id;

    // Where the listener is: live from the player when it has this book,
    // otherwise the saved position.
    var here =
        ref.watch(libraryProgressProvider).value?[book.id]?.fraction ?? 0;
    Chapter? hereChapter;
    var hereOffset = 0;
    if (loaded && player.currentChunks.isNotEmpty) {
      hereChapter = player.currentChapter;
      hereOffset = player
          .currentChunks[player.currentChunkIndex.clamp(
            0,
            player.currentChunks.length - 1,
          )]
          .start;
      here = fractionOfBook(book, hereChapter!.id, hereOffset);
    }
    final pace = _pace();

    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final count = bookmarks.value?.length ?? 0;

        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  book.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: serifFamily,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            actions: [
              if (_tab == _Tab.bookmarks)
                PopupMenuButton<_Order>(
                  icon: const Icon(Icons.sort_rounded),
                  tooltip: 'Order',
                  initialValue: _order,
                  onSelected: (order) => setState(() => _order = order),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _Order.position,
                      child: Text('By place in the book'),
                    ),
                    PopupMenuItem(
                      value: _Order.newest,
                      child: Text('Newest first'),
                    ),
                  ],
                ),
            ],
          ),
          extendBodyBehindAppBar: true,
          body: DecoratedBox(
            decoration: BoxDecoration(gradient: playerBackground(scheme)),
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<_Tab>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: scheme.surface.withValues(
                            alpha: 0.6,
                          ),
                          selectedBackgroundColor: scheme.primary,
                          selectedForegroundColor: scheme.onPrimary,
                        ),
                        segments: [
                          ButtonSegment(
                            value: _Tab.bookmarks,
                            icon: const Icon(Icons.bookmarks_outlined),
                            label: Text(
                              count == 0 ? 'Bookmarks' : 'Bookmarks  $count',
                            ),
                          ),
                          const ButtonSegment(
                            value: _Tab.history,
                            icon: Icon(Icons.history_rounded),
                            label: Text('History'),
                          ),
                        ],
                        selected: {_tab},
                        onSelectionChanged: (value) =>
                            setState(() => _tab = value.first),
                      ),
                    ),
                  ),
                  Expanded(
                    child: switch (_tab) {
                      _Tab.bookmarks => bookmarks.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => _Message(
                          icon: Icons.error_outline_rounded,
                          text: 'Could not load the bookmarks: $e',
                        ),
                        data: (list) => _bookmarkList(
                          context,
                          list,
                          here: here,
                          hereChapter: hereChapter,
                          hereOffset: hereOffset,
                          pace: pace,
                        ),
                      ),
                      _Tab.history => events.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => _Message(
                          icon: Icons.error_outline_rounded,
                          text: 'Could not load the history: $e',
                        ),
                        data: (list) => _historyList(context, list, pace),
                      ),
                    },
                  ),
                ],
              ),
            ),
          ),
          floatingActionButton: _tab == _Tab.bookmarks && loaded
              ? FloatingActionButton.extended(
                  onPressed: () => _saveMoment(player),
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: const Text('Save this moment'),
                )
              : null,
        );
      },
    );
  }

  Widget _bookmarkList(
    BuildContext context,
    List<Bookmark> all, {
    required double here,
    required Chapter? hereChapter,
    required int hereOffset,
    required double pace,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();

    double fractionOf(Bookmark b) =>
        fractionOfBook(book, b.chapterId, _offsetOf(b));

    final counts = <BookmarkKind, int>{};
    for (final b in all) {
      counts[b.kind] = (counts[b.kind] ?? 0) + 1;
    }

    // The last bookmark of a kind takes its filter away with it.
    final filter = counts.containsKey(_filter) ? _filter : null;

    final shown = [
      for (final b in all)
        if ((filter == null || b.kind == filter) &&
            _chapter(b.chapterId) != null)
          b,
    ];
    if (_order == _Order.position) {
      shown.sort((a, b) => fractionOf(a).compareTo(fractionOf(b)));
    }

    final rows = <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: BookProgressBar(
          fraction: here,
          weights: [for (final c in book.chapters) c.wordCount],
          markers: [for (final b in all) fractionOf(b)],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
        child: Row(
          children: [
            Text(
              '${(here * 100).floor()}% of book',
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.primary,
              ),
            ),
            const Spacer(),
            Text(
              '${formatDuration(durationForWords((totalWords(book) * (1 - here)).round(), wordsPerMinute: pace, speed: 1))} left',
              style: theme.textTheme.labelLarge,
            ),
          ],
        ),
      ),
      if (all.isNotEmpty)
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _FilterChip(
                label: 'All',
                count: all.length,
                selected: filter == null,
                onSelected: () => setState(() => _filter = null),
              ),
              for (final kind in BookmarkKind.values)
                if ((counts[kind] ?? 0) > 0)
                  _FilterChip(
                    label: bookmarkKindLabel(kind),
                    count: counts[kind]!,
                    icon: _kindIcon(kind),
                    selected: filter == kind,
                    onSelected: () => setState(() => _filter = kind),
                  ),
            ],
          ),
        ),
    ];

    if (all.isEmpty) {
      rows.add(
        const _Message(
          icon: Icons.bookmark_border_rounded,
          text:
              'No bookmarks yet. While a book is playing, save a moment to '
              'come back to: a line you loved, a note, a quote.',
        ),
      );
    }

    // "You are here" sits among the bookmarks at the listening position.
    final showHere =
        hereChapter != null && _order == _Order.position && filter == null;
    var hereShown = false;
    String? lastChapter;

    void addHere() {
      if (!showHere || hereShown) return;
      hereShown = true;
      if (lastChapter != hereChapter.id) {
        rows.add(_ChapterHeading(chapter: hereChapter));
        lastChapter = hereChapter.id;
      }
      rows.add(
        _HereCard(
          place: _placeLabel(hereChapter, hereOffset, pace),
          percent: (here * 100).floor(),
        ),
      );
    }

    for (final b in shown) {
      final chapter = _chapter(b.chapterId)!;
      if (showHere && fractionOf(b) > here) addHere();
      if (_order == _Order.position && lastChapter != chapter.id) {
        rows.add(_ChapterHeading(chapter: chapter));
        lastChapter = chapter.id;
      }
      rows.add(
        _BookmarkCard(
          bookmark: b,
          title: b.note.isNotEmpty
              ? b.note
              : _excerpt(chapter, _offsetOf(b)),
          subtitle:
              '${_placeLabel(chapter, _offsetOf(b), pace).split(' · ').last} · ${(fractionOf(b) * 100).floor()}%'
              '${_order == _Order.newest ? ' · ch. ${chapter.index + 1}' : ''}',
          date: shortRelativeDay(b.createdAt, now),
          onTap: () => _jump(chapter, _offsetOf(b)),
          onAction: (action) => _onBookmarkAction(action, b),
        ),
      );
    }
    if (all.isNotEmpty) addHere();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      children: rows,
    );
  }

  static String _excerpt(Chapter chapter, int offset) {
    final text = chapter.textContent;
    if (text.isEmpty) return chapter.title;
    final start = offset.clamp(0, text.length);
    var end = (start + 90).clamp(0, text.length);
    final slice = text
        .substring(start, end)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (slice.isEmpty) return chapter.title;
    return end < text.length ? '$slice…' : slice;
  }

  Widget _historyList(
    BuildContext context,
    List<PlaybackEvent> events,
    double pace,
  ) {
    if (events.isEmpty) {
      return const _Message(
        icon: Icons.history_rounded,
        text:
            'Plays, pauses and sleep timers show up here, so you can find '
            'your place after dozing off or an interruption.',
      );
    }

    final now = DateTime.now();
    final groups = <(String, List<PlaybackEvent>)>[];
    for (final event in events) {
      final label = historyGroupLabel(event.createdAt, now);
      if (groups.isEmpty || groups.last.$1 != label) {
        groups.add((label, [event]));
      } else {
        groups.last.$2.add(event);
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        for (final (label, list) in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ),
          _HistoryGroup(
            events: list,
            placeFor: (event) {
              final chapter = _chapter(event.chapterId);
              return chapter == null
                  ? null
                  : _placeLabel(chapter, event.charOffset, pace);
            },
            onJump: (event) {
              final chapter = _chapter(event.chapterId);
              if (chapter != null) _jump(chapter, event.charOffset);
            },
          ),
        ],
      ],
    );
  }

  Future<void> _saveMoment(PlayerState player) async {
    final chapter = player.currentChapter;
    if (chapter == null || player.currentChunks.isEmpty) return;
    final index = player.currentChunkIndex.clamp(
      0,
      player.currentChunks.length - 1,
    );
    final chunk = player.currentChunks[index];

    final result = await showDialog<(String, BookmarkKind)>(
      context: context,
      builder: (ctx) => BookmarkDialog(
        title: 'Save this moment',
        place:
            '${chapter.title} · ${(fractionOfBook(book, chapter.id, chunk.start) * 100).floor()}%',
        sentence: chunk.text.trim(),
      ),
    );
    if (result == null) return;

    await ref
        .read(bookmarkNotifierProvider.notifier)
        .addBookmark(
          book.id,
          chapter.id,
          index,
          chunk.start,
          result.$1,
          kind: result.$2,
        );
  }

  Future<void> _onBookmarkAction(
    _BookmarkAction action,
    Bookmark bookmark,
  ) async {
    final notifier = ref.read(bookmarkNotifierProvider.notifier);
    switch (action) {
      case _BookmarkAction.edit:
        final result = await showDialog<(String, BookmarkKind)>(
          context: context,
          builder: (ctx) => BookmarkDialog(
            title: 'Edit bookmark',
            initialNote: bookmark.note,
            initialKind: bookmark.kind,
          ),
        );
        if (result == null) return;
        await notifier.updateBookmark(
          bookmark,
          note: result.$1,
          kind: result.$2,
        );
      case _BookmarkAction.delete:
        await notifier.deleteBookmark(book.id, bookmark.id);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Bookmark deleted'),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => notifier.addBookmark(
                bookmark.bookId,
                bookmark.chapterId,
                bookmark.chunkIndex,
                _offsetOf(bookmark),
                bookmark.note,
                kind: bookmark.kind,
                createdAt: bookmark.createdAt,
              ),
            ),
          ),
        );
    }
  }
}

IconData _kindIcon(BookmarkKind kind) => switch (kind) {
  BookmarkKind.bookmark => Icons.bookmark_rounded,
  BookmarkKind.note => Icons.sticky_note_2_rounded,
  BookmarkKind.favorite => Icons.favorite_rounded,
  BookmarkKind.quote => Icons.format_quote_rounded,
};

ShapeBorder _kindShape(BookmarkKind kind) => switch (kind) {
  BookmarkKind.bookmark => cloverShape,
  BookmarkKind.note => RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  ),
  BookmarkKind.favorite => softCookieShape,
  BookmarkKind.quote => hexagonShape,
};

String _kindName(BookmarkKind kind) => switch (kind) {
  BookmarkKind.bookmark => 'Bookmark',
  BookmarkKind.note => 'Note',
  BookmarkKind.favorite => 'Favorite',
  BookmarkKind.quote => 'Quote',
};

class _FilterChip extends StatelessWidget {
  final String label;
  final int count;
  final IconData? icon;
  final bool selected;
  final VoidCallback onSelected;

  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onSelected,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: FilterChip(
        avatar: icon == null ? null : Icon(icon, size: 18),
        label: Text('$label  $count'),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onSelected(),
      ),
    );
  }
}

class _ChapterHeading extends StatelessWidget {
  final Chapter chapter;

  const _ChapterHeading({required this.chapter});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
      child: Text(
        'Chapter ${chapter.index + 1} · ${chapter.title}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall?.copyWith(
          fontFamily: serifFamily,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class _BookmarkCard extends StatelessWidget {
  final Bookmark bookmark;
  final String title;
  final String subtitle;
  final String date;
  final VoidCallback onTap;
  final ValueChanged<_BookmarkAction> onAction;

  const _BookmarkCard({
    required this.bookmark,
    required this.title,
    required this.subtitle,
    required this.date,
    required this.onTap,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final favorite = bookmark.kind == BookmarkKind.favorite;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: scheme.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: () => onAction(_BookmarkAction.edit),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
            child: Row(
              children: [
                ShapedIcon(
                  icon: _kindIcon(bookmark.kind),
                  shape: _kindShape(bookmark.kind),
                  background: favorite
                      ? scheme.tertiaryContainer
                      : scheme.primaryContainer,
                  foreground: favorite
                      ? scheme.tertiary
                      : scheme.onPrimaryContainer,
                  size: 48,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bookmark.kind == BookmarkKind.quote &&
                                bookmark.note.isNotEmpty
                            ? '“$title”'
                            : title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: serifFamily,
                          fontStyle: bookmark.kind == BookmarkKind.quote
                              ? FontStyle.italic
                              : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  date,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                PopupMenuButton<_BookmarkAction>(
                  tooltip: 'Bookmark options',
                  icon: Icon(
                    Icons.more_vert_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                  onSelected: onAction,
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _BookmarkAction.edit,
                      child: Text('Edit'),
                    ),
                    PopupMenuItem(
                      value: _BookmarkAction.delete,
                      child: Text('Delete'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HereCard extends StatelessWidget {
  final String place;
  final int percent;

  const _HereCard({required this.place, required this.percent});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
        decoration: BoxDecoration(
          color: scheme.primary,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Row(
          children: [
            ShapedIcon(
              icon: Icons.graphic_eq_rounded,
              shape: cookieShape,
              background: scheme.onPrimary.withValues(alpha: 0.18),
              foreground: scheme.onPrimary,
              size: 48,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You are here',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFamily: serifFamily,
                      color: scheme.onPrimary,
                    ),
                  ),
                  Text(
                    '${place.split(' · ').last} · $percent%',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onPrimary.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One part of the day's listening, as a timeline.
class _HistoryGroup extends StatelessWidget {
  final List<PlaybackEvent> events;
  final String? Function(PlaybackEvent) placeFor;
  final ValueChanged<PlaybackEvent> onJump;

  const _HistoryGroup({
    required this.events,
    required this.placeFor,
    required this.onJump,
  });

  static (IconData, String) _describe(PlaybackEventKind kind) => switch (kind) {
    PlaybackEventKind.play => (Icons.play_arrow_rounded, 'Played'),
    PlaybackEventKind.pause => (Icons.pause_rounded, 'Paused'),
    PlaybackEventKind.interrupted => (
      Icons.phone_in_talk_rounded,
      'Interrupted',
    ),
    PlaybackEventKind.unplugged => (
      Icons.headset_off_rounded,
      'Headphones unplugged',
    ),
    PlaybackEventKind.sleepOn => (Icons.bedtime_outlined, 'Sleep timer on'),
    PlaybackEventKind.sleepEnded => (
      Icons.bedtime_off_outlined,
      'Sleep timer ended',
    ),
    PlaybackEventKind.shook => (
      Icons.vibration_rounded,
      'Shook to keep listening',
    ),
    PlaybackEventKind.finished => (Icons.task_alt_rounded, 'Finished the book'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final localizations = MaterialLocalizations.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          for (var i = 0; i < events.length; i++)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 64,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        localizations.formatTimeOfDay(
                          TimeOfDay.fromDateTime(events[i].createdAt),
                        ),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 36,
                    child: Column(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _isSleep(events[i].kind)
                                ? scheme.tertiaryContainer
                                : scheme.primaryContainer,
                          ),
                          child: Icon(
                            _describe(events[i].kind).$1,
                            size: 20,
                            color: _isSleep(events[i].kind)
                                ? scheme.onTertiaryContainer
                                : scheme.onPrimaryContainer,
                          ),
                        ),
                        if (i < events.length - 1)
                          Expanded(
                            child: Container(
                              width: 2,
                              color: scheme.outlineVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _describe(events[i].kind).$2,
                            style: theme.textTheme.titleSmall,
                          ),
                          if (placeFor(events[i]) case final place?) ...[
                            const SizedBox(height: 6),
                            ActionChip(
                              label: Text(place),
                              visualDensity: VisualDensity.compact,
                              backgroundColor: scheme.secondaryContainer,
                              side: BorderSide.none,
                              shape: const StadiumBorder(),
                              onPressed: () => onJump(events[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static bool _isSleep(PlaybackEventKind kind) =>
      kind == PlaybackEventKind.sleepOn ||
      kind == PlaybackEventKind.sleepEnded ||
      kind == PlaybackEventKind.shook;
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Message({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Title and kind for a bookmark. Returns the note and kind, or null when
/// cancelled. A quote starts out as the sentence being read.
class BookmarkDialog extends StatefulWidget {
  final String title;
  final String? place;
  final String? sentence;
  final String initialNote;
  final BookmarkKind initialKind;

  const BookmarkDialog({
    super.key,
    required this.title,
    this.place,
    this.sentence,
    this.initialNote = '',
    this.initialKind = BookmarkKind.bookmark,
  });

  @override
  State<BookmarkDialog> createState() => _BookmarkDialogState();
}

class _BookmarkDialogState extends State<BookmarkDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialNote,
  );
  late BookmarkKind _kind = widget.initialKind;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pick(BookmarkKind kind) {
    setState(() => _kind = kind);
    final sentence = widget.sentence;
    if (kind == BookmarkKind.quote &&
        sentence != null &&
        _controller.text.trim().isEmpty) {
      _controller.text = sentence;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.place != null) ...[
              Text(widget.place!, style: theme.textTheme.bodySmall),
              const SizedBox(height: 16),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final kind in BookmarkKind.values)
                  ChoiceChip(
                    avatar: Icon(_kindIcon(kind), size: 18),
                    label: Text(_kindName(kind)),
                    selected: _kind == kind,
                    showCheckmark: false,
                    onSelected: (_) => _pick(kind),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: widget.initialNote.isNotEmpty,
              maxLength: _kind == BookmarkKind.quote ? 600 : 160,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _kind == BookmarkKind.quote
                    ? 'Quote'
                    : 'Title (optional)',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop((_controller.text.trim(), _kind)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
