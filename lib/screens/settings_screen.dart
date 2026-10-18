import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/playback_settings.dart';
import '../providers/appearance_provider.dart';
import '../providers/backup_provider.dart';
import '../providers/pronunciation_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/stats_provider.dart';
import '../theme/app_theme.dart';
import '../theme/shapes.dart';
import '../widgets/listening_settings.dart';
import 'pronunciation_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(backupProvider, (previous, next) {
      final message = next.message;
      if (message == null || message == previous?.message) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: next.isError
              ? Theme.of(context).colorScheme.error
              : null,
        ),
      );
      ref.read(backupProvider.notifier).clearMessage();
    });

    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Settings'),
            Text(
              'Make Narrately yours',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const _AppearanceCard(),
          const SizedBox(height: 16),
          _SettingsCard(
            title: 'Listening',
            children: const [
              _Padded(child: _SkipStepper()),
              SizedBox(height: 8),
              ListeningSettings(showSkip: false),
            ],
          ),
          const SizedBox(height: 16),
          _SettingsCard(
            title: 'Reading along',
            children: [
              _Padded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Text size', style: theme.textTheme.titleMedium),
                    Consumer(
                      builder: (context, ref, child) {
                        final fontSize =
                            ref.watch(statsProvider).stats?.preferredFontSize ??
                            18.0;
                        return Text(
                          '${fontSize.toInt()} pt',
                          style: TextStyle(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const _FontSizeSlider(),
              _Padded(
                child: Text(
                  'For the text shown when read-along is on in the player.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const _SettingsCard(
            title: 'Spoken text',
            children: [TextCleanupSettings(), _PronunciationsTile()],
          ),
          const SizedBox(height: 16),
          const _SettingsCard(
            title: 'Daily goal',
            children: [_Padded(child: _DailyGoalPicker())],
          ),
          const SizedBox(height: 16),
          const _SettingsCard(title: 'Backup', children: [_BackupSection()]),
          const SizedBox(height: 16),
          const _SettingsCard(
            title: 'About',
            children: [
              ListTile(
                leading: Icon(Icons.info_outline_rounded),
                title: Text('Narrately'),
                subtitle: _VersionText(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A rounded card with a serif title, the unit this screen is built from.
class _SettingsCard extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final Color? color;

  const _SettingsCard({
    required this.title,
    required this.children,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // List tiles bring their own 16 px of padding, so the card adds only a
    // little; everything else is wrapped in [_Padded] to line up with them.
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(32),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Padded(child: Text(title, style: theme.textTheme.headlineSmall)),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

/// Content that is not a list tile, inset to line up with the card title.
class _Padded extends StatelessWidget {
  final Widget child;

  const _Padded({required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: child,
    );
  }
}

class _AppearanceCard extends ConsumerWidget {
  const _AppearanceCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final themeMode = ref.watch(themeProvider);
    final appearance = ref.watch(appearanceProvider);
    final notifier = ref.read(appearanceProvider.notifier);
    final label = theme.textTheme.titleSmall?.copyWith(
      color: scheme.onPrimaryContainer,
    );

    return _SettingsCard(
      title: 'Appearance',
      color: scheme.primaryContainer,
      children: [
        _Padded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Theme', style: label),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final (mode, key, name) in const [
                    (ThemeMode.system, 'system', 'Follow system'),
                    (ThemeMode.light, 'light', 'Light'),
                    (ThemeMode.dark, 'dark', 'Dark'),
                  ]) ...[
                    if (mode != ThemeMode.system) const SizedBox(width: 10),
                    Expanded(
                      child: _ThemeChoice(
                        mode: mode,
                        label: name,
                        seed: paletteFor(appearance.palette).seed,
                        pureBlack: appearance.pureBlack,
                        selected: themeMode == mode,
                        onTap: () =>
                            ref.read(themeProvider.notifier).setThemeMode(key),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              _SwitchRow(
                icon: Icons.contrast_rounded,
                title: 'Pure black',
                subtitle: 'Saves battery on OLED screens in the dark theme.',
                value: appearance.pureBlack,
                onChanged: notifier.setPureBlack,
              ),
              const SizedBox(height: 8),
              _SwitchRow(
                icon: Icons.palette_outlined,
                title: 'Colours from the cover',
                subtitle:
                    'Each book tints its player and card with its own cover.',
                value: appearance.coverColors,
                onChanged: notifier.setCoverColors,
              ),
              const SizedBox(height: 20),
              Text('Colour scheme', style: label),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final palette in appPalettes)
                    _Swatch(
                      palette: palette,
                      selected:
                          palette.key == paletteFor(appearance.palette).key,
                      onTap: () => notifier.setPalette(palette.key),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                paletteFor(appearance.palette).name,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: ShapeDecoration(
                  color: scheme.primary,
                  shape: cookieShape,
                ),
                child: Icon(icon, color: scheme.onPrimary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onPrimaryContainer.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

/// A miniature of the player in one theme, to choose by look rather than by
/// name.
class _ThemeChoice extends StatelessWidget {
  final ThemeMode mode;
  final String label;
  final Color seed;
  final bool pureBlack;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeChoice({
    required this.mode,
    required this.label,
    required this.seed,
    required this.pureBlack,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final light = schemeFromSeed(seed, Brightness.light);
    final dark = schemeFromSeed(seed, Brightness.dark, pureBlack: pureBlack);

    return Semantics(
      button: true,
      selected: selected,
      label: '$label theme',
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: selected ? scheme.primary : Colors.transparent,
                  width: 3,
                ),
              ),
              child: AspectRatio(
                aspectRatio: 0.78,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        painter: _MiniPlayerPainter(
                          mode == ThemeMode.dark ? dark : light,
                        ),
                      ),
                      if (mode == ThemeMode.system)
                        ClipPath(
                          clipper: _DiagonalClipper(),
                          child: CustomPaint(painter: _MiniPlayerPainter(dark)),
                        ),
                      if (selected)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: ShapeDecoration(
                              color: scheme.primary,
                              shape: softCookieShape,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onPrimaryContainer,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiagonalClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _MiniPlayerPainter extends CustomPainter {
  final ColorScheme scheme;

  _MiniPlayerPainter(this.scheme);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = scheme.surface);

    final cover = Rect.fromLTWH(w * 0.24, h * 0.1, w * 0.52, w * 0.52);
    canvas.drawRRect(
      RRect.fromRectAndRadius(cover, Radius.circular(w * 0.08)),
      Paint()..color = scheme.primaryContainer,
    );

    void line(double y, double from, double to, Color color, double thickness) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          w * from,
          y,
          w * to,
          y + thickness,
          Radius.circular(thickness),
        ),
        Paint()..color = color,
      );
    }

    final top = cover.bottom + h * 0.07;
    line(top, 0.16, 0.84, scheme.onSurface, h * 0.03);
    line(
      top + h * 0.07,
      0.26,
      0.74,
      scheme.onSurfaceVariant.withValues(alpha: 0.6),
      h * 0.025,
    );
    line(top + h * 0.15, 0.12, 0.52, scheme.primary, h * 0.025);
    line(top + h * 0.15, 0.56, 0.88, scheme.secondaryContainer, h * 0.025);

    final button = Rect.fromCenter(
      center: Offset(w / 2, top + h * 0.3),
      width: w * 0.26,
      height: w * 0.26,
    );
    canvas.drawPath(
      cookieShape.getOuterPath(button),
      Paint()..color = scheme.primary,
    );
    final play = Path()
      ..moveTo(
        button.center.dx - button.width * 0.12,
        button.center.dy - button.height * 0.18,
      )
      ..lineTo(button.center.dx + button.width * 0.2, button.center.dy)
      ..lineTo(
        button.center.dx - button.width * 0.12,
        button.center.dy + button.height * 0.18,
      )
      ..close();
    canvas.drawPath(play, Paint()..color = scheme.onPrimary);
  }

  @override
  bool shouldRepaint(_MiniPlayerPainter old) => old.scheme != scheme;
}

/// One colour scheme, shown as its main colour over two of its tones.
class _Swatch extends StatelessWidget {
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  const _Swatch({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  static final Map<(String, Brightness), ColorScheme> _schemes = {};

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final scheme = _schemes.putIfAbsent((
      palette.key,
      brightness,
    ), () => schemeFromSeed(palette.seed, brightness));

    return Semantics(
      button: true,
      selected: selected,
      label: '${palette.name} colour scheme',
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 60,
          height: 60,
          child: CustomPaint(
            painter: _SwatchPainter(
              scheme,
              selected ? cookieShape : const CircleBorder(),
            ),
            child: selected
                ? Center(
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.surface, width: 2),
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: scheme.onPrimary,
                      ),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

class _SwatchPainter extends CustomPainter {
  final ColorScheme scheme;
  final ShapeBorder shape;

  _SwatchPainter(this.scheme, this.shape);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipPath(shape.getOuterPath(rect));
    canvas.drawRect(
      Rect.fromLTRB(0, 0, size.width, size.height / 2),
      Paint()..color = scheme.primary,
    );
    canvas.drawRect(
      Rect.fromLTRB(0, size.height / 2, size.width / 2, size.height),
      Paint()..color = scheme.secondaryContainer,
    );
    canvas.drawRect(
      Rect.fromLTRB(size.width / 2, size.height / 2, size.width, size.height),
      Paint()..color = scheme.tertiaryContainer,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SwatchPainter old) =>
      old.scheme != scheme || old.shape != shape;
}

/// How far the skip buttons jump, with a preview of the buttons.
class _SkipStepper extends ConsumerWidget {
  const _SkipStepper();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = ref.watch(settingsProvider.select((s) => s.skipWords));
    const options = PlaybackSettings.skipWordOptions;
    final index = options.indexOf(words);
    final notifier = ref.read(settingsProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Skip amount', style: theme.textTheme.titleMedium),
        Text(
          'How far rewind and fast forward jump.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            IconButton.filledTonal(
              icon: const Icon(Icons.remove_rounded),
              tooltip: 'Shorter',
              onPressed: index <= 0
                  ? null
                  : () => notifier.setSkipWords(options[index - 1]),
            ),
            Expanded(
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _MiniButton(icon: Icons.replay_rounded, scheme: scheme),
                      const SizedBox(width: 6),
                      Container(
                        width: 36,
                        height: 36,
                        decoration: ShapeDecoration(
                          color: scheme.primary,
                          shape: cookieShape,
                        ),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 20,
                          color: scheme.onPrimary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _MiniButton(
                        icon: Icons.replay_rounded,
                        scheme: scheme,
                        flip: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    skipSpokenLabel(words),
                    style: theme.textTheme.titleLarge,
                  ),
                ],
              ),
            ),
            IconButton.filledTonal(
              icon: const Icon(Icons.add_rounded),
              tooltip: 'Longer',
              onPressed: index < 0 || index >= options.length - 1
                  ? null
                  : () => notifier.setSkipWords(options[index + 1]),
            ),
          ],
        ),
      ],
    );
  }
}

class _MiniButton extends StatelessWidget {
  final IconData icon;
  final ColorScheme scheme;
  final bool flip;

  const _MiniButton({
    required this.icon,
    required this.scheme,
    this.flip = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 30,
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Transform.flip(
        flipX: flip,
        child: Icon(icon, size: 18, color: scheme.onSecondaryContainer),
      ),
    );
  }
}

class _PronunciationsTile extends ConsumerWidget {
  const _PronunciationsTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(pronunciationProvider).length;

    return ListTile(
      leading: const Icon(Icons.record_voice_over_outlined),
      title: const Text('Pronunciations'),
      subtitle: Text(
        count == 0
            ? 'Teach the voice names and words it gets wrong.'
            : count == 1
            ? '1 word'
            : '$count words',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const PronunciationScreen())),
    );
  }
}

class _BackupSection extends ConsumerWidget {
  const _BackupSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backup = ref.watch(backupProvider);

    return Column(
      children: [
        if (backup.isBusy) const LinearProgressIndicator(),
        ListTile(
          leading: const Icon(Icons.save_alt_rounded),
          title: const Text('Save a backup'),
          subtitle: const Text(
            'Books, positions, bookmarks, shelves, pronunciations and '
            'streaks in one file.',
          ),
          enabled: !backup.isBusy,
          onTap: () => ref.read(backupProvider.notifier).exportBackup(),
        ),
        Divider(
          height: 1,
          color: Theme.of(context).colorScheme.outlineVariant
              .withValues(alpha: 0.3),
        ),
        ListTile(
          leading: const Icon(Icons.settings_backup_restore_rounded),
          title: const Text('Restore a backup'),
          subtitle: const Text('Replaces everything currently in the app.'),
          enabled: !backup.isBusy,
          onTap: () => _confirmRestore(context, ref),
        ),
      ],
    );
  }

  Future<void> _confirmRestore(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore backup?'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        content: const Text(
          'Your current library, listening positions, bookmarks and streaks '
          'are replaced by the ones in the backup. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(
              'Restore',
              style: TextStyle(color: Theme.of(ctx).colorScheme.onError),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await ref.read(backupProvider.notifier).restoreBackup();
  }
}

class _FontSizeSlider extends ConsumerStatefulWidget {
  const _FontSizeSlider();

  @override
  ConsumerState<_FontSizeSlider> createState() => _FontSizeSliderState();
}

class _FontSizeSliderState extends ConsumerState<_FontSizeSlider> {
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(statsProvider).stats?.preferredFontSize ?? 18.0;
    final value = (_dragValue ?? saved).clamp(12.0, 32.0);

    return Slider(
      value: value,
      min: 12.0,
      max: 32.0,
      divisions: 10,
      label: '${value.toInt()} pt',
      onChanged: (v) => setState(() => _dragValue = v),
      onChangeEnd: (v) {
        // Persist once the drag settles; writing on every frame hammered sqflite.
        ref.read(statsProvider.notifier).setFontSize(v);
        setState(() => _dragValue = null);
      },
    );
  }
}

class _DailyGoalPicker extends ConsumerWidget {
  const _DailyGoalPicker();

  static const List<int> _options = [5, 10, 15, 30, 45, 60];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goalSeconds = ref.watch(statsProvider).stats?.dailyGoalSeconds ?? 900;
    final goalMinutes = goalSeconds ~/ 60;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Listen each day',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '$goalMinutes min',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: _options.map((minutes) {
            return ChoiceChip(
              label: Text('$minutes min'),
              selected: goalMinutes == minutes,
              onSelected: (_) =>
                  ref.read(statsProvider.notifier).setDailyGoal(minutes * 60),
            );
          }).toList(),
        ),
      ],
    );
  }
}

class _VersionText extends StatefulWidget {
  const _VersionText();

  @override
  State<_VersionText> createState() => _VersionTextState();
}

class _VersionTextState extends State<_VersionText> {
  String _version = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(
        () => _version = 'Version ${info.version} (${info.buildNumber})',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _version = 'Version unavailable');
    }
  }

  @override
  Widget build(BuildContext context) => Text(_version);
}
