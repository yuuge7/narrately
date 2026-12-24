import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../providers/appearance_provider.dart';
import '../providers/player_provider.dart';
import '../providers/stats_provider.dart';
import '../providers/epub_providers.dart';
import '../providers/settings_provider.dart';
import '../models/book.dart';
import '../models/chapter.dart';
import '../services/listening_estimate.dart';
import '../services/reading_progress.dart';
import '../services/time_labels.dart';
import '../services/voice_matcher.dart';
import '../theme/app_theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/book_theme.dart';
import '../widgets/expressive.dart';
import '../widgets/listening_settings.dart';
import '../widgets/player_sheets.dart';
import 'book_detail_screen.dart';
import 'book_search_screen.dart';
import 'bookmarks_screen.dart';
import 'pronunciation_screen.dart';

enum _PlayerMenu { search, bookmarks, pronunciation, details }

/// Now playing. The cover, tinted throughout with the cover's own colours,
/// or the text being read when read-along is on.
class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chapter = ref.watch(playerProvider.select((s) => s.currentChapter));
    // The theme wraps the whole screen, so dialogs opened from it are built
    // from a context that already carries the cover's colours.
    return BookTheme(book: _bookFor(ref, chapter), child: const _PlayerView());
  }
}

Book? _bookFor(WidgetRef ref, Chapter? chapter) {
  if (chapter == null) return null;
  for (final book in ref.watch(libraryProvider.select((s) => s.books))) {
    if (book.id == chapter.bookId) return book;
  }
  return null;
}

class _PlayerView extends ConsumerStatefulWidget {
  const _PlayerView();

  @override
  ConsumerState<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends ConsumerState<_PlayerView> {
  @override
  Widget build(BuildContext context) {
    final chapter = ref.watch(playerProvider.select((s) => s.currentChapter));
    final book = _bookFor(ref, chapter);
    final readAlong = ref.watch(appearanceProvider.select((a) => a.readAlong));

    ref.listen(statsProvider, (previous, next) {
      if (previous?.stats?.goalReachedToday == false &&
          next.stats?.goalReachedToday == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Daily goal reached. Nice listening.')),
        );
      }
    });

    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: playerBackground(scheme)),
        child: SafeArea(
          child: chapter == null || book == null
              ? _NothingPlaying(onClose: () => Navigator.of(context).pop())
              : _PlayerBody(
                  book: book,
                  chapter: chapter,
                  readAlong: readAlong,
                  onMenu: (item) => _onMenu(item, book, chapter),
                ),
        ),
      ),
    );
  }

  void _onMenu(_PlayerMenu item, Book book, Chapter chapter) {
    switch (item) {
      case _PlayerMenu.search:
        Navigator.of(
          context,
        ).push(
          MaterialPageRoute(
            builder: (_) => BookSearchScreen(book: book, fromPlayer: true),
          ),
        );
      case _PlayerMenu.bookmarks:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => BookmarksScreen(book: book, fromPlayer: true),
          ),
        );
      case _PlayerMenu.pronunciation:
        _fixPronunciation(book);
      case _PlayerMenu.details:
        Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => BookDetailScreen(book: book)));
    }
  }

  /// Opens the pronunciation editor on the word being spoken, which is nearly
  /// always the one the listener just heard go wrong.
  Future<void> _fixPronunciation(Book book) async {
    final state = ref.read(playerProvider);
    String? word;
    final spoken = ref.read(spokenWordProvider);
    if (spoken != null &&
        spoken.chunkIndex < state.currentChunks.length &&
        spoken.chunkIndex == state.currentChunkIndex) {
      final text = state.currentChunks[spoken.chunkIndex].text;
      if (spoken.start >= 0 &&
          spoken.end <= text.length &&
          spoken.start < spoken.end) {
        word = text
            .substring(spoken.start, spoken.end)
            .replaceAll(
              RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true),
              '',
            );
      }
    }

    await ref.read(playerProvider.notifier).pause();
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => PronunciationDialog(
        initialPattern: word == null || word.isEmpty ? null : word,
        initialLanguage: primaryLanguageCode(book.language),
      ),
    );
  }
}

class _NothingPlaying extends StatelessWidget {
  final VoidCallback onClose;

  const _NothingPlaying({required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: IconButton.filledTonal(
              icon: const Icon(Icons.expand_more_rounded),
              tooltip: 'Close player',
              onPressed: onClose,
            ),
          ),
        ),
        const Expanded(child: Center(child: CircularProgressIndicator())),
      ],
    );
  }
}

class _PlayerBody extends ConsumerWidget {
  final Book book;
  final Chapter chapter;
  final bool readAlong;
  final ValueChanged<_PlayerMenu> onMenu;

  const _PlayerBody({
    required this.book,
    required this.chapter,
    required this.readAlong,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(playerProvider);
    final notifier = ref.read(playerProvider.notifier);

    final chunks = state.currentChunks;
    final offset = chunks.isEmpty
        ? 0
        : chunks[state.currentChunkIndex.clamp(0, chunks.length - 1)].start;
    final pace = notifier.wordsPerMinute;
    final bookFraction = fractionOfBook(book, chapter.id, offset);
    final bookLeft = durationForWords(
      remainingWordsInBook(book, chapter, offset),
      wordsPerMinute: pace,
      speed: state.playbackSpeed,
    );

    return Column(
      children: [
        _TopBar(
          onClose: () => Navigator.of(context).pop(),
          onChapters: () => showChapterSheet(context, book),
          onMenu: onMenu,
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: readAlong
                ? const _ReadAlong(key: ValueKey('text'))
                : Padding(
                    key: const ValueKey('cover'),
                    padding: const EdgeInsets.fromLTRB(40, 8, 40, 16),
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(32),
                            boxShadow: [
                              BoxShadow(
                                color: scheme.shadow.withValues(alpha: 0.18),
                                blurRadius: 32,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                          child: CoverArt(book: book, radius: 32),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                book.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(height: 1.15),
              ),
              const SizedBox(height: 2),
              Text(
                book.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: serifFamily,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              BookProgressBar(
                fraction: bookFraction,
                weights: [for (final c in book.chapters) c.wordCount],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    '${(bookFraction * 100).floor()}% of book',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${formatDuration(bookLeft)} left',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _ChapterRow(
            book: book,
            chapter: chapter,
            onPrevious: chapter.index > 0
                ? notifier.skipToPreviousChapter
                : null,
            onNext: chapter.index < book.chapters.length - 1
                ? notifier.skipToNextChapter
                : null,
            onChapters: () => showChapterSheet(context, book),
          ),
        ),
        const SizedBox(height: 4),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: _ChapterSeek(),
        ),
        const SizedBox(height: 4),
        const _Transport(),
        const SizedBox(height: 16),
        _Toolbar(book: book, readAlong: readAlong),
        const SizedBox(height: 16),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  final VoidCallback onClose;
  final VoidCallback onChapters;
  final ValueChanged<_PlayerMenu> onMenu;

  const _TopBar({
    required this.onClose,
    required this.onChapters,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tonal = IconButton.styleFrom(
      backgroundColor: scheme.surface.withValues(alpha: 0.5),
      foregroundColor: scheme.onSurface,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          IconButton(
            style: tonal,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            tooltip: 'Close player',
            onPressed: onClose,
          ),
          const Spacer(),
          IconButton(
            style: tonal,
            icon: const Icon(Icons.toc_rounded),
            tooltip: 'Chapters',
            onPressed: onChapters,
          ),
          const SizedBox(width: 8),
          PopupMenuButton<_PlayerMenu>(
            style: tonal,
            tooltip: 'More',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: onMenu,
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _PlayerMenu.bookmarks,
                child: ListTile(
                  leading: Icon(Icons.bookmarks_outlined),
                  title: Text('Bookmarks and history'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: _PlayerMenu.search,
                child: ListTile(
                  leading: Icon(Icons.search_rounded),
                  title: Text('Search in book'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: _PlayerMenu.pronunciation,
                child: ListTile(
                  leading: Icon(Icons.record_voice_over_outlined),
                  title: Text('Fix a pronunciation'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: _PlayerMenu.details,
                child: ListTile(
                  leading: Icon(Icons.info_outline_rounded),
                  title: Text('Book details'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Previous chapter, the chapter's name (which opens the chapter list), and
/// next chapter.
class _ChapterRow extends StatelessWidget {
  final Book book;
  final Chapter chapter;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onChapters;

  const _ChapterRow({
    required this.book,
    required this.chapter,
    required this.onPrevious,
    required this.onNext,
    required this.onChapters,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tones = _PlayerTones(scheme);
    final round = IconButton.styleFrom(
      backgroundColor: tones.button,
      foregroundColor: tones.onButton,
      disabledBackgroundColor: tones.button.withValues(alpha: 0.4),
      fixedSize: const Size(56, 56),
    );

    return Row(
      children: [
        IconButton(
          style: round,
          icon: const Icon(Icons.skip_previous_rounded),
          tooltip: 'Previous chapter',
          onPressed: onPrevious,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Material(
            color: tones.pill,
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onChapters,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Chapter ${chapter.index + 1} of ${book.chapters.length}',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                          Text(
                            chapter.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontFamily: serifFamily,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.expand_more_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          style: round,
          icon: const Icon(Icons.skip_next_rounded),
          tooltip: 'Next chapter',
          onPressed: onNext,
        ),
      ],
    );
  }
}

/// Seek bar and clock for the chapter. Follows the spoken word when the
/// engine reports one, so the clock moves smoothly within a sentence.
class _ChapterSeek extends ConsumerStatefulWidget {
  const _ChapterSeek();

  @override
  ConsumerState<_ChapterSeek> createState() => _ChapterSeekState();
}

class _ChapterSeekState extends ConsumerState<_ChapterSeek> {
  double? _scrub;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(playerProvider);
    final word = ref.watch(spokenWordProvider);
    final notifier = ref.read(playerProvider.notifier);
    final chapter = state.currentChapter;
    final chunks = state.currentChunks;

    if (chapter == null || chunks.isEmpty || chapter.textContent.isEmpty) {
      return const SizedBox(height: 72);
    }

    final index = state.currentChunkIndex.clamp(0, chunks.length - 1);
    var offset = chunks[index].start;
    if (word != null && word.chunkIndex == index) offset += word.start;
    final playing = (offset / chapter.textContent.length).clamp(0.0, 1.0);
    final fraction = _scrub ?? playing;

    final total = durationForWords(
      chapter.wordCount,
      wordsPerMinute: notifier.wordsPerMinute,
      speed: state.playbackSpeed,
    );
    final elapsed = total * fraction;
    final left = total - elapsed;
    final clock = theme.textTheme.labelLarge?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final back = state.jumpBack;

    return Column(
      children: [
        WavySeekBar(
          value: fraction,
          playing: state.isPlaying && _scrub == null,
          semanticValue: (value) =>
              '${formatClock(total * value)} of ${formatClock(total)}',
          onChanged: (value) => setState(() => _scrub = value),
          onChangeEnd: (value) {
            setState(() => _scrub = null);
            notifier.seekToFraction(value);
          },
          onChangeCancel: () => setState(() => _scrub = null),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(
            height: 32,
            child: Row(
              children: [
                Text(formatClock(elapsed), style: clock),
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: back == null
                      ? const SizedBox.shrink()
                      : ActionChip(
                          key: ValueKey(back),
                          avatar: const Icon(Icons.undo_rounded, size: 16),
                          label: Text(
                            back.chapterId == chapter.id
                                ? 'Back to ${formatClock(back.position)}'
                                : 'Back to ch. ${back.chapterIndex + 1}',
                          ),
                          visualDensity: VisualDensity.compact,
                          backgroundColor: scheme.tertiaryContainer,
                          labelStyle: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.onTertiaryContainer,
                          ),
                          side: BorderSide.none,
                          shape: const StadiumBorder(),
                          onPressed: notifier.undoJump,
                        ),
                ),
                const Spacer(),
                Text('-${formatClock(left)}', style: clock),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Rewind, play/pause and fast-forward.
class _Transport extends ConsumerWidget {
  const _Transport();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final playing = ref.watch(playerProvider.select((s) => s.isPlaying));
    final hasText = ref.watch(
      playerProvider.select((s) => s.currentChunks.isNotEmpty),
    );
    final notifier = ref.read(playerProvider.notifier);
    final skip = skipSpokenLabel(
      ref.watch(settingsProvider.select((s) => s.skipWords)),
    );
    final tones = _PlayerTones(scheme);
    final side = IconButton.styleFrom(
      backgroundColor: tones.button,
      foregroundColor: tones.onButton,
      fixedSize: const Size(76, 76),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          style: side,
          iconSize: 34,
          icon: const Icon(Icons.replay_rounded),
          tooltip: 'Back $skip',
          onPressed: hasText ? notifier.rewind : null,
        ),
        const SizedBox(width: 20),
        PlayPauseButton(
          playing: playing,
          size: 100,
          onPressed: hasText
              ? () => playing ? notifier.pause() : notifier.resume()
              : null,
        ),
        const SizedBox(width: 20),
        IconButton(
          style: side,
          iconSize: 34,
          icon: Transform.flip(
            flipX: true,
            child: const Icon(Icons.replay_rounded),
          ),
          tooltip: 'Forward $skip',
          onPressed: hasText ? notifier.fastForward : null,
        ),
      ],
    );
  }
}

/// The player's own tones, picked so each control stands off the tinted
/// background in both themes: light buttons on a dark background, and in
/// the light theme a pill paler than the background and a toolbar deeper.
class _PlayerTones {
  final Color button;
  final Color onButton;
  final Color pill;
  final Color toolbar;

  factory _PlayerTones(ColorScheme scheme) {
    if (scheme.brightness == Brightness.dark) {
      return _PlayerTones._(
        button: scheme.primaryContainer,
        onButton: scheme.onPrimaryContainer,
        pill: Color.lerp(scheme.primaryContainer, scheme.surface, 0.45)!,
        toolbar: scheme.primaryFixedDim,
      );
    }
    return _PlayerTones._(
      button: scheme.primaryFixedDim.withValues(alpha: 0.7),
      onButton: scheme.onPrimaryFixed,
      pill: scheme.surface.withValues(alpha: 0.6),
      toolbar: Color.lerp(scheme.primaryFixedDim, scheme.primary, 0.2)!,
    );
  }

  const _PlayerTones._({
    required this.button,
    required this.onButton,
    required this.pill,
    required this.toolbar,
  });
}

/// Sleep timer, speed, bookmarks, voice and read-along, in one floating pill.
class _Toolbar extends ConsumerWidget {
  final Book book;
  final bool readAlong;

  const _Toolbar({required this.book, required this.readAlong});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sleepEnd = ref.watch(
      playerProvider.select((s) => s.sleepTimerEndTime),
    );
    final sleepAtEnd = ref.watch(
      playerProvider.select((s) => s.stopAtChapterEnd),
    );
    final speed = ref.watch(playerProvider.select((s) => s.playbackSpeed));
    final foreground = scheme.onPrimaryFixed;

    Widget item({
      required String tooltip,
      required VoidCallback onPressed,
      required Widget child,
      bool active = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          child: Material(
            color: active ? scheme.onPrimaryFixedVariant : Colors.transparent,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Container(
                height: 48,
                constraints: const BoxConstraints(minWidth: 52),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                child: IconTheme(
                  data: IconThemeData(
                    color: active ? scheme.primaryFixed : foreground,
                    size: 24,
                  ),
                  child: DefaultTextStyle.merge(
                    style: theme.textTheme.labelLarge!.copyWith(
                      color: active ? scheme.primaryFixed : foreground,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final sleepActive = sleepEnd != null || sleepAtEnd;
    final customSpeed = (speed - 1.0).abs() > 0.001;

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: ShapeDecoration(
        color: _PlayerTones(scheme).toolbar,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item(
            tooltip: 'Sleep timer',
            active: sleepActive,
            onPressed: () => showSleepTimerSheet(context),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  sleepActive ? Icons.bedtime_rounded : Icons.bedtime_outlined,
                ),
                if (sleepEnd != null) ...[
                  const SizedBox(width: 6),
                  SleepCountdown(endTime: sleepEnd),
                ] else if (sleepAtEnd) ...[
                  const SizedBox(width: 6),
                  const Text('Chapter'),
                ],
              ],
            ),
          ),
          item(
            tooltip: 'Narration speed',
            active: customSpeed,
            onPressed: () => showSpeedSheet(context),
            child: customSpeed
                ? Text('${_trim(speed)}×')
                : const Icon(Icons.speed_rounded),
          ),
          item(
            tooltip: 'Bookmarks',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => BookmarksScreen(book: book, fromPlayer: true),
              ),
            ),
            child: const Icon(Icons.bookmarks_outlined),
          ),
          item(
            tooltip: 'Voice',
            onPressed: () => showVoiceSheet(context, ref),
            child: const Icon(Icons.record_voice_over_outlined),
          ),
          item(
            tooltip: readAlong ? 'Show cover' : 'Read along',
            active: readAlong,
            onPressed: () =>
                ref.read(appearanceProvider.notifier).setReadAlong(!readAlong),
            child: const Icon(Icons.article_outlined),
          ),
        ],
      ),
    );
  }

  static String _trim(double speed) {
    final text = speed.toStringAsFixed(2);
    return text.replaceFirst(RegExp(r'0$'), '');
  }
}

/// The chapter text, with the sentence being read picked out and followed.
class _ReadAlong extends ConsumerStatefulWidget {
  const _ReadAlong({super.key});

  @override
  ConsumerState<_ReadAlong> createState() => _ReadAlongState();
}

class _ReadAlongState extends ConsumerState<_ReadAlong> {
  final ItemScrollController _scroll = ItemScrollController();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(playerProvider);
    final fontSize = ref.watch(statsProvider).stats?.preferredFontSize ?? 18.0;

    ref.listen<int>(playerProvider.select((s) => s.currentChunkIndex), (
      previous,
      next,
    ) {
      if (previous != next && _scroll.isAttached) {
        _scroll.scrollTo(
          index: next,
          alignment: 0.3,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeInOutCubic,
        );
      }
    });

    if (state.currentChunks.isEmpty) {
      return Center(
        child: Text(
          'This chapter has no text.',
          style: theme.textTheme.bodyLarge,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: ColoredBox(
          color: scheme.surface.withValues(alpha: 0.55),
          child: ShaderMask(
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.black,
                Colors.black,
                Colors.transparent,
              ],
              stops: [0, 0.08, 0.92, 1],
            ).createShader(rect),
            blendMode: BlendMode.dstIn,
            child: ScrollablePositionedList.builder(
              itemScrollController: _scroll,
              initialScrollIndex: state.currentChunkIndex.clamp(
                0,
                state.currentChunks.length - 1,
              ),
              initialAlignment: 0.3,
              padding: const EdgeInsets.symmetric(vertical: 24),
              itemCount: state.currentChunks.length,
              itemBuilder: (context, index) {
                final active = index == state.currentChunkIndex;
                final text = state.currentChunks[index].text;
                final style = theme.textTheme.bodyLarge?.copyWith(
                  fontSize: fontSize,
                  fontFamily: serifFamily,
                  height: 1.6,
                  color: active
                      ? scheme.onSurface
                      : scheme.onSurface.withValues(alpha: 0.5),
                );

                return GestureDetector(
                  onTap: () {
                    final chapter = state.currentChapter;
                    if (chapter == null) return;
                    ref
                        .read(playerProvider.notifier)
                        .jumpTo(chapter, state.currentChunks[index].start);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 4,
                    ),
                    // Only the sentence being read watches the word position,
                    // so a word change does not rebuild every other line.
                    child: active
                        ? _ActiveChunkText(
                            text: text,
                            chunkIndex: index,
                            style: style,
                          )
                        : Text(text, style: style),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The sentence being narrated, with the engine's current word picked out.
///
/// Android only reports word boundaries from API 26 on, and never for a voice
/// that does not support it, so this degrades to plain text rather than
/// depending on the callback arriving.
class _ActiveChunkText extends ConsumerWidget {
  final String text;
  final int chunkIndex;
  final TextStyle? style;

  const _ActiveChunkText({
    required this.text,
    required this.chunkIndex,
    required this.style,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final word = ref.watch(spokenWordProvider);
    final scheme = Theme.of(context).colorScheme;

    final inRange =
        word != null &&
        word.chunkIndex == chunkIndex &&
        word.start >= 0 &&
        word.end <= text.length &&
        word.start < word.end;

    if (!inRange) return Text(text, style: style);

    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: text.substring(0, word.start)),
          TextSpan(
            text: text.substring(word.start, word.end),
            style: TextStyle(
              color: scheme.onPrimaryContainer,
              backgroundColor: scheme.primaryContainer,
            ),
          ),
          TextSpan(text: text.substring(word.end)),
        ],
      ),
    );
  }
}
