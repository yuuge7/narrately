import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../models/book.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../services/listening_estimate.dart';
import '../services/time_labels.dart';
import '../theme/app_theme.dart';

/// The chapters of [book], with the one playing picked out. Tapping one
/// opens it from the start.
Future<void> showChapterSheet(BuildContext context, Book book) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * 0.72,
      child: _ChapterList(book: book),
    ),
  );
}

class _ChapterList extends ConsumerWidget {
  final Book book;

  const _ChapterList({required this.book});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = ref.watch(playerProvider.select((s) => s.currentChapter));
    final speed = ref.watch(playerProvider.select((s) => s.playbackSpeed));
    final pace = ref.read(playerProvider.notifier).wordsPerMinute;
    final currentIndex = current == null
        ? 0
        : book.chapters.indexWhere((c) => c.id == current.id).clamp(0, 1 << 30);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Row(
            children: [
              Expanded(
                child: Text('Chapters', style: theme.textTheme.headlineSmall),
              ),
              Text(
                '${book.chapters.length}',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ScrollablePositionedList.builder(
            initialScrollIndex: (currentIndex - 2).clamp(0, book.chapters.length),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
            itemCount: book.chapters.length,
            itemBuilder: (context, index) {
              final chapter = book.chapters[index];
              final isCurrent = chapter.id == current?.id;
              final length = durationForWords(
                chapter.wordCount,
                wordsPerMinute: pace,
                speed: speed,
              );

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Material(
                  color: isCurrent ? scheme.secondaryContainer : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: SizedBox(
                      width: 32,
                      child: Center(
                        child: isCurrent
                            ? Icon(Icons.graphic_eq_rounded, color: scheme.primary)
                            : Text(
                                '${index + 1}',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                      ),
                    ),
                    title: Text(
                      chapter.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: serifFamily,
                        color: isCurrent ? scheme.onSecondaryContainer : null,
                      ),
                    ),
                    trailing: Text(
                      formatClock(length),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      ref.read(playerProvider.notifier).openChapter(chapter);
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Sleep timer: a few common lengths, the end of the chapter, and while one
/// is running, ways to add time or turn it off.
Future<void> showSleepTimerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => const _SleepTimerSheet(),
  );
}

class _SleepTimerSheet extends ConsumerWidget {
  const _SleepTimerSheet();

  static const List<int> _minutes = [5, 10, 15, 30, 45, 60];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(playerProvider);
    final notifier = ref.read(playerProvider.notifier);
    final fade = ref.watch(settingsProvider.select((s) => s.sleepFade));
    final shake = ref.watch(settingsProvider.select((s) => s.shakeToReset));

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sleep timer', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 16),
            if (state.sleepTimerEndTime != null) ...[
              Center(
                child: SleepCountdown(
                  endTime: state.sleepTimerEndTime!,
                  style: theme.textTheme.displayMedium?.copyWith(
                    color: scheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () => notifier.extendSleepTimer(5),
                      child: const Text('+5 min'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () => notifier.extendSleepTimer(15),
                      child: const Text('+15 min'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        notifier.setSleepTimer(0);
                        Navigator.of(context).pop();
                      },
                      child: const Text('Turn off'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text('Start again', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
            ] else if (state.stopAtChapterEnd) ...[
              Text(
                'Stops when this chapter ends.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () {
                  notifier.setSleepTimer(0);
                  Navigator.of(context).pop();
                },
                child: const Text('Turn off'),
              ),
              const SizedBox(height: 24),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final minutes in _minutes)
                  ActionChip(
                    avatar: const Icon(Icons.bedtime_outlined, size: 18),
                    label: Text('$minutes min'),
                    onPressed: () {
                      notifier.setSleepTimer(minutes);
                      Navigator.of(context).pop();
                    },
                  ),
                ActionChip(
                  avatar: const Icon(Icons.last_page_rounded, size: 18),
                  label: const Text('End of chapter'),
                  onPressed: () {
                    notifier.sleepAtChapterEnd();
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Fade out at the end'),
              subtitle: const Text(
                'Lowers the volume over the last minute and a half.',
              ),
              value: fade,
              onChanged: ref.read(settingsProvider.notifier).setSleepFade,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Shake to keep listening'),
              subtitle: const Text(
                'Starts the timer over, even a couple of minutes after it '
                'stopped the book.',
              ),
              value: shake,
              onChanged: ref.read(settingsProvider.notifier).setShakeToReset,
            ),
          ],
        ),
      ),
    );
  }
}

/// Counts down to [endTime], once a second.
class SleepCountdown extends StatefulWidget {
  final DateTime endTime;
  final TextStyle? style;

  const SleepCountdown({super.key, required this.endTime, this.style});

  @override
  State<SleepCountdown> createState() => _SleepCountdownState();
}

class _SleepCountdownState extends State<SleepCountdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var left = widget.endTime.difference(DateTime.now());
    if (left.isNegative) left = Duration.zero;
    return Text(formatClock(left), style: widget.style);
  }
}

/// Narration speed: a slider with fine steps, and the common presets.
Future<void> showSpeedSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => const _SpeedSheet(),
  );
}

class _SpeedSheet extends ConsumerStatefulWidget {
  const _SpeedSheet();

  @override
  ConsumerState<_SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends ConsumerState<_SpeedSheet> {
  static const List<double> _presets = [0.8, 1.0, 1.2, 1.5, 1.8, 2.0];
  static const double _min = 0.5;
  static const double _max = 2.0;

  double? _dragValue;

  void _apply(double value) {
    final rounded = (value * 20).round() / 20;
    setState(() => _dragValue = null);
    ref.read(playerProvider.notifier).setSpeed(rounded.clamp(_min, _max));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final saved = ref.watch(playerProvider.select((s) => s.playbackSpeed));
    final value = (_dragValue ?? saved).clamp(_min, _max);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Narration speed', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              'Saved for this book.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton.filledTonal(
                  icon: const Icon(Icons.remove_rounded),
                  tooltip: 'Slower',
                  onPressed: value <= _min ? null : () => _apply(value - 0.05),
                ),
                Expanded(
                  child: Text(
                    '${value.toStringAsFixed(2)}×',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IconButton.filledTonal(
                  icon: const Icon(Icons.add_rounded),
                  tooltip: 'Faster',
                  onPressed: value >= _max ? null : () => _apply(value + 0.05),
                ),
              ],
            ),
            Slider(
              value: value,
              min: _min,
              max: _max,
              divisions: 30,
              label: '${value.toStringAsFixed(2)}×',
              onChanged: (v) => setState(() => _dragValue = v),
              onChangeEnd: _apply,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in _presets)
                  ChoiceChip(
                    label: Text('$preset×'),
                    selected: (saved - preset).abs() < 0.001,
                    onSelected: (_) => _apply(preset),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Voice and pitch. The voice list comes from the engine, so it is fetched
/// before the sheet opens.
Future<void> showVoiceSheet(BuildContext context, WidgetRef ref) async {
  List<Map<String, String>> voices;
  try {
    voices = await ref.read(ttsServiceProvider).getVoices();
  } catch (e) {
    voices = const [];
  }
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.95,
      builder: (ctx, controller) =>
          _VoiceSheet(voices: voices, controller: controller),
    ),
  );
}

class _VoiceSheet extends ConsumerStatefulWidget {
  final List<Map<String, String>> voices;
  final ScrollController controller;

  const _VoiceSheet({required this.voices, required this.controller});

  @override
  ConsumerState<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends ConsumerState<_VoiceSheet> {
  double? _pitch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = ref.watch(playerProvider);
    final notifier = ref.read(playerProvider.notifier);
    final pitch = (_pitch ?? state.playbackPitch).clamp(0.5, 2.0);

    // Voices for the book's language first, then the rest.
    final language = state.voiceLocale?.split(RegExp('[-_]')).first;
    final voices = [...widget.voices]..sort((a, b) {
        final aMatch = a['locale']?.startsWith(language ?? '\u0000') ?? false;
        final bMatch = b['locale']?.startsWith(language ?? '\u0000') ?? false;
        if (aMatch != bMatch) return aMatch ? -1 : 1;
        return '${a['locale']}${a['name']}'.compareTo('${b['locale']}${b['name']}');
      });

    return ListView(
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      children: [
        Text('Voice', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 16),
        Row(
          children: [
            Text('Pitch', style: theme.textTheme.titleMedium),
            const Spacer(),
            Text(
              pitch.toStringAsFixed(2),
              style: theme.textTheme.titleMedium?.copyWith(color: scheme.primary),
            ),
          ],
        ),
        Slider(
          value: pitch,
          min: 0.5,
          max: 2.0,
          divisions: 15,
          onChanged: (v) => setState(() => _pitch = v),
          onChangeEnd: (v) {
            setState(() => _pitch = null);
            notifier.setPitch(v);
          },
        ),
        const SizedBox(height: 8),
        Text('Voices on this phone', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (voices.isEmpty)
          Text(
            'No voices were reported by the speech engine. Install one in '
            'Android\'s text-to-speech settings.',
            style: theme.textTheme.bodyMedium,
          )
        else
          for (final voice in voices)
            _VoiceTile(
              voice: voice,
              selected: voice['name'] == state.voiceName &&
                  voice['locale'] == state.voiceLocale,
              onTap: () async {
                // The message about a failure shows on the screen below.
                if (!await notifier.setVoice(voice) &&
                    context.mounted &&
                    (ModalRoute.of(context)?.isCurrent ?? false)) {
                  Navigator.of(context).pop();
                }
              },
            ),
      ],
    );
  }
}

class _VoiceTile extends StatelessWidget {
  final Map<String, String> voice;
  final bool selected;
  final VoidCallback onTap;

  const _VoiceTile({
    required this.voice,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          dense: true,
          leading: Icon(
            selected ? Icons.check_circle_rounded : Icons.record_voice_over_outlined,
            color: selected ? scheme.primary : null,
          ),
          title: Text(voice['name'] ?? ''),
          subtitle: Text(voice['locale'] ?? ''),
          onTap: onTap,
        ),
      ),
    );
  }
}
