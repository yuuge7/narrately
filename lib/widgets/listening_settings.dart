import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/playback_settings.dart';
import '../providers/settings_provider.dart';

/// How narration moves through the text: skips, pauses, voices.
class ListeningSettings extends ConsumerWidget {
  /// False where the skip length has a control of its own on the screen.
  final bool showSkip;

  const ListeningSettings({super.key, this.showSkip = true});

  /// The skip sizes are stored in words, which is what the player can count,
  /// and shown as the time they take at an ordinary pace.
  static const Map<int, String> _skipLabels = {
    25: '10 s',
    50: '20 s',
    75: '30 s',
    150: '1 min',
  };

  static const Map<int, String> _pauseLabels = {
    0: 'None',
    300: 'Short',
    600: 'Medium',
    1000: 'Long',
  };

  // Not const: a double cannot be the key of a constant map.
  static final Map<double, String> _dialogueLabels = {
    1.0: 'Off',
    0.88: 'Lower',
    1.12: 'Higher',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Column(
      children: [
        if (showSkip) ...[
          _ChoiceSetting<int>(
            title: 'Skip buttons',
            subtitle: 'About how far back and forward they jump.',
            options: _skipLabels,
            selected: settings.skipWords,
            onSelected: notifier.setSkipWords,
          ),
          const _SettingDivider(),
        ],
        _ChoiceSetting<int>(
          title: 'Pause between paragraphs',
          subtitle: 'A breath at each paragraph, twice as long between chapters.',
          options: _pauseLabels,
          selected: settings.paragraphPauseMs,
          onSelected: notifier.setParagraphPause,
        ),
        const _SettingDivider(),
        _ChoiceSetting<double>(
          title: 'Dialogue voice',
          subtitle: 'Reads speech — in quotes, or after a dialogue dash — '
              'at a different pitch from the narration.',
          options: _dialogueLabels,
          selected: settings.dialoguePitch,
          onSelected: notifier.setDialoguePitch,
        ),
        const _SettingDivider(),
        SwitchListTile(
          title: const Text('Step back after a pause'),
          subtitle: const Text(
            'Resumes a sentence or two earlier, and further back after a '
            'long break.',
          ),
          value: settings.autoRewind,
          onChanged: notifier.setAutoRewind,
        ),
        const _SettingDivider(),
        SwitchListTile(
          title: const Text('Fade out the sleep timer'),
          subtitle: const Text(
            'Lowers the volume sentence by sentence before a timed sleep '
            'timer stops the narration.',
          ),
          value: settings.sleepFade,
          onChanged: notifier.setSleepFade,
        ),
      ],
    );
  }
}

/// What gets left out or reworded when the text is read aloud. None of it
/// changes the text on screen.
class TextCleanupSettings extends ConsumerWidget {
  const TextCleanupSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Column(
      children: [
        SwitchListTile(
          title: const Text('Skip footnote markers'),
          subtitle: const Text('Leaves out [12], ¹² and stray asterisks.'),
          value: settings.skipFootnotes,
          onChanged: notifier.setSkipFootnotes,
        ),
        const _SettingDivider(),
        SwitchListTile(
          title: const Text('Skip web links'),
          subtitle: const Text('Does not spell out addresses.'),
          value: settings.skipUrls,
          onChanged: notifier.setSkipUrls,
        ),
        const _SettingDivider(),
        SwitchListTile(
          title: const Text('Skip page numbers and headers'),
          subtitle: const Text(
            'In PDFs, where they are mixed into the text of every page.',
          ),
          value: settings.skipPageFurniture,
          onChanged: notifier.setSkipPageFurniture,
        ),
        const _SettingDivider(),
        SwitchListTile(
          title: const Text('Read abbreviations in full'),
          subtitle: const Text(
            '“dl.” as “domnul”, “nr. 5” as “numărul 5”, “e.g.” as '
            '“for example”.',
          ),
          value: settings.expandAbbreviations,
          onChanged: notifier.setExpandAbbreviations,
        ),
        const _SettingDivider(),
        SwitchListTile(
          title: const Text('Read Roman numerals as numbers'),
          subtitle: const Text(
            '“Capitolul IV” as “Capitolul 4”, “al XIX-lea” as “al 19-lea”.',
          ),
          value: settings.romanNumerals,
          onChanged: notifier.setRomanNumerals,
        ),
      ],
    );
  }
}

class _SettingDivider extends StatelessWidget {
  const _SettingDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.3),
    );
  }
}

class _ChoiceSetting<T> extends StatelessWidget {
  final String title;
  final String subtitle;
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;

  const _ChoiceSetting({
    required this.title,
    required this.subtitle,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in options.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: entry.key == selected,
                  onSelected: (_) => onSelected(entry.key),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The label for the skip buttons at the current setting.
String skipLabel(PlaybackSettings settings) =>
    ListeningSettings._skipLabels[settings.skipWords] ??
    '${settings.skipWords} words';

/// The same, spelled out, for screen readers and the settings stepper.
String skipSpokenLabel(int skipWords) => switch (skipWords) {
      25 => '10 seconds',
      50 => '20 seconds',
      75 => '30 seconds',
      150 => '1 minute',
      _ => '$skipWords words',
    };
