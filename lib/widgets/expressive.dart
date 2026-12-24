import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/shapes.dart';

/// Linear progress drawn the way current Material does it: a rounded active
/// track, a small gap, the rest of the track, and a dot marking the end.
class ProgressLine extends StatelessWidget {
  final double value;
  final double height;
  final Color? color;
  final Color? trackColor;

  const ProgressLine({
    super.key,
    required this.value,
    this.height = 4,
    this.color,
    this.trackColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _ProgressLinePainter(
          value: value.clamp(0.0, 1.0),
          color: color ?? scheme.primary,
          trackColor: trackColor ?? scheme.secondaryContainer,
        ),
      ),
    );
  }
}

class _ProgressLinePainter extends CustomPainter {
  final double value;
  final Color color;
  final Color trackColor;

  _ProgressLinePainter({
    required this.value,
    required this.color,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final radius = Radius.circular(h / 2);
    final active = Paint()..color = color;
    final track = Paint()..color = trackColor;

    final end = size.width * value;
    if (end > 0) {
      canvas.drawRRect(
        RRect.fromLTRBR(0, 0, math.max(end, h), h, radius),
        active,
      );
    }

    final trackStart = end > 0 ? end + h : 0.0;
    if (trackStart < size.width - h) {
      canvas.drawRRect(
        RRect.fromLTRBR(trackStart, 0, size.width, h, radius),
        track,
      );
      canvas.drawCircle(
        Offset(size.width - h / 2, h / 2),
        h / 2 * 0.8,
        active,
      );
    }
  }

  @override
  bool shouldRepaint(_ProgressLinePainter old) =>
      old.value != value || old.color != color || old.trackColor != trackColor;
}

/// The big play/pause button. A cookie while paused, settling into a rounded
/// square while playing.
class PlayPauseButton extends StatelessWidget {
  final bool playing;
  final VoidCallback? onPressed;
  final double size;
  final Color? color;
  final Color? iconColor;

  const PlayPauseButton({
    super.key,
    required this.playing,
    required this.onPressed,
    this.size = 96,
    this.color,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = playing ? playingButtonShape : pausedButtonShape;

    return Semantics(
      button: true,
      label: playing ? 'Pause' : 'Play',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
        width: size,
        height: size,
        decoration: ShapeDecoration(
          color: color ?? scheme.primary,
          shape: shape,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: shape,
            onTap: onPressed,
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  key: ValueKey(playing),
                  size: size * 0.42,
                  color: iconColor ?? scheme.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Seek bar for the chapter. The played part ripples like a sound wave while
/// narration runs and lies flat when it is paused.
class WavySeekBar extends StatefulWidget {
  final double value;
  final bool playing;

  /// Called while dragging, so the caller can preview the time.
  final ValueChanged<double>? onChanged;

  /// Called when the finger lifts, with the position to seek to.
  final ValueChanged<double> onChangeEnd;

  /// Called instead of [onChangeEnd] when the touch turns out not to be meant
  /// for the bar, as when the system's back gesture takes it over.
  final VoidCallback? onChangeCancel;

  /// What a screen reader says for a position on the bar, 0.0 to 1.0.
  final String Function(double value) semanticValue;

  const WavySeekBar({
    super.key,
    required this.value,
    required this.playing,
    required this.onChangeEnd,
    required this.semanticValue,
    this.onChanged,
    this.onChangeCancel,
  });

  @override
  State<WavySeekBar> createState() => _WavySeekBarState();
}

class _WavySeekBarState extends State<WavySeekBar>
    with TickerProviderStateMixin {
  static const double _padding = 12;

  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late final AnimationController _amplitude = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 350),
  );

  double? _dragValue;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant WavySeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) _syncMotion();
  }

  void _syncMotion() {
    // Reduced motion: the wave is decoration, so it simply stays flat.
    final reduce = WidgetsBinding
        .instance.platformDispatcher.accessibilityFeatures.disableAnimations;
    if (widget.playing && !reduce) {
      _phase.repeat();
      _amplitude.forward();
    } else {
      _amplitude.reverse().whenComplete(() {
        if (mounted && !widget.playing) _phase.stop();
      });
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    _amplitude.dispose();
    super.dispose();
  }

  double _fractionAt(double dx, double width) {
    final usable = width - _padding * 2;
    if (usable <= 0) return 0;
    return ((dx - _padding) / usable).clamp(0.0, 1.0);
  }

  void _update(double dx, double width) {
    final fraction = _fractionAt(dx, width);
    setState(() => _dragValue = fraction);
    widget.onChanged?.call(fraction);
  }

  void _finish() {
    final value = _dragValue;
    if (value == null) return;
    widget.onChangeEnd(value);
    // Held until the parent reports the new position, so the thumb does not
    // jump back to the old one for a frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _dragValue = null);
    });
  }

  /// The touch is no longer a tap. That is how every drag begins as well, so
  /// it only counts as cancelled if a drag has not taken over by the time the
  /// gestures have settled who owns the touch.
  Future<void> _tapCancelled() async {
    await Future<void>.microtask(() {});
    if (!mounted || _dragging || _dragValue == null) return;
    setState(() => _dragValue = null);
    widget.onChangeCancel?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = (_dragValue ?? widget.value).clamp(0.0, 1.0);
    final further = (value + 0.05).clamp(0.0, 1.0);
    final back = (value - 0.05).clamp(0.0, 1.0);

    return Semantics(
      slider: true,
      label: 'Position in chapter',
      value: widget.semanticValue(value),
      increasedValue: widget.semanticValue(further),
      decreasedValue: widget.semanticValue(back),
      onIncrease: () => widget.onChangeEnd(further),
      onDecrease: () => widget.onChangeEnd(back),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              _dragging = true;
              _update(d.localPosition.dx, width);
            },
            onHorizontalDragUpdate: (d) => _update(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) {
              _dragging = false;
              _finish();
            },
            onTapCancel: _tapCancelled,
            onTapDown: (d) => _update(d.localPosition.dx, width),
            onTapUp: (_) => _finish(),
            child: SizedBox(
              height: 44,
              width: width,
              child: AnimatedBuilder(
                animation: Listenable.merge([_phase, _amplitude]),
                builder: (context, _) => CustomPaint(
                  painter: _WavePainter(
                    value: value,
                    phase: _phase.value,
                    amplitude: Curves.easeInOut.transform(_amplitude.value),
                    dragging: _dragValue != null,
                    active: scheme.primary,
                    track: scheme.primary.withValues(alpha: 0.24),
                    padding: _padding,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final double value;
  final double phase;
  final double amplitude;
  final bool dragging;
  final Color active;
  final Color track;
  final double padding;

  _WavePainter({
    required this.value,
    required this.phase,
    required this.amplitude,
    required this.dragging,
    required this.active,
    required this.track,
    required this.padding,
  });

  static const double _stroke = 4;
  static const double _wavelength = 26;
  static const double _waveHeight = 3.5;
  static const double _gap = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final start = padding;
    final end = size.width - padding;
    final thumbX = start + (end - start) * value;

    final activePaint = Paint()
      ..color = active
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final trackPaint = Paint()
      ..color = track
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final activeEnd = thumbX - _gap;
    if (activeEnd > start) {
      final path = Path()..moveTo(start, cy);
      for (var x = start; x <= activeEnd; x += 1.5) {
        final y = cy +
            amplitude *
                _waveHeight *
                math.sin((x / _wavelength - phase) * 2 * math.pi);
        path.lineTo(x, y);
      }
      canvas.drawPath(path, activePaint);
    }

    final trackStart = thumbX + _gap;
    if (trackStart < end) {
      canvas.drawLine(Offset(trackStart, cy), Offset(end, cy), trackPaint);
      canvas.drawCircle(Offset(end, cy), 2, Paint()..color = active);
    }

    final thumbWidth = dragging ? 3.0 : 4.0;
    final thumbHeight = dragging ? 32.0 : 26.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(thumbX, cy),
          width: thumbWidth,
          height: thumbHeight,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = active,
    );
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.value != value ||
      old.phase != phase ||
      old.amplitude != amplitude ||
      old.dragging != dragging ||
      old.active != active ||
      old.track != track;
}

/// The whole book as a row of dashes, one per chapter and as long as the
/// chapter is, filled up to the listening position.
class BookProgressBar extends StatelessWidget {
  final double fraction;

  /// Word count of each chapter, in order.
  final List<int> weights;

  /// Positions (0–1) to mark above the bar, such as bookmarks.
  final List<double> markers;

  const BookProgressBar({
    super.key,
    required this.fraction,
    required this.weights,
    this.markers = const [],
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: markers.isEmpty ? 18 : 30,
      width: double.infinity,
      child: CustomPaint(
        painter: _BookBarPainter(
          fraction: fraction.clamp(0.0, 1.0),
          weights: weights,
          markers: markers,
          active: scheme.primary,
          track: scheme.primary.withValues(alpha: 0.22),
          ring: scheme.surfaceContainerLowest,
          marker: scheme.tertiary,
        ),
      ),
    );
  }
}

class _BookBarPainter extends CustomPainter {
  final double fraction;
  final List<int> weights;
  final List<double> markers;
  final Color active;
  final Color track;
  final Color ring;
  final Color marker;

  _BookBarPainter({
    required this.fraction,
    required this.weights,
    required this.markers,
    required this.active,
    required this.track,
    required this.ring,
    required this.marker,
  });

  /// Past this many chapters the dashes would be slivers, so the bar is
  /// drawn as one line.
  static const int _maxSegments = 48;
  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height - 9;
    const thumbRadius = 7.0;
    final left = thumbRadius;
    final right = size.width - thumbRadius;
    final width = right - left;
    final position = left + width * fraction;

    for (final m in markers) {
      final x = left + width * m.clamp(0.0, 1.0);
      canvas.drawCircle(Offset(x, 5), 4, Paint()..color = marker);
    }

    void dash(double from, double to, bool filled) {
      if (to - from < 0.5) return;
      final h = filled ? 6.0 : 4.0;
      canvas.drawRRect(
        RRect.fromLTRBR(from, cy - h / 2, to, cy + h / 2, Radius.circular(h / 2)),
        Paint()..color = filled ? active : track,
      );
    }

    final count = weights.length;
    if (count <= 1 || count > _maxSegments) {
      dash(left, position, true);
      dash(position, right, false);
    } else {
      final total = weights.fold<int>(0, (a, b) => a + b);
      final floor = total == 0 ? 1.0 : total * 0.006;
      final scaled = [
        for (final w in weights) total == 0 ? 1.0 : math.max(w.toDouble(), floor),
      ];
      final sum = scaled.fold<double>(0, (a, b) => a + b);
      final usable = width - _gap * (count - 1);

      var x = left;
      for (final w in scaled) {
        final segment = usable * w / sum;
        final end = x + segment;
        if (end <= position) {
          dash(x, end, true);
        } else if (x >= position) {
          dash(x, end, false);
        } else {
          dash(x, position, true);
          dash(position, end, false);
        }
        x = end + _gap;
      }
    }

    canvas.drawCircle(Offset(position, cy), thumbRadius + 1.5, Paint()..color = ring);
    canvas.drawCircle(Offset(position, cy), thumbRadius - 1, Paint()..color = active);
  }

  @override
  bool shouldRepaint(_BookBarPainter old) =>
      old.fraction != fraction ||
      old.weights != weights ||
      old.markers != markers ||
      old.active != active ||
      old.track != track;
}

/// Small tonal pill holding a count, next to a section title.
class CountBadge extends StatelessWidget {
  final int count;

  const CountBadge(this.count, {super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$count',
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: scheme.onSecondaryContainer,
            ),
      ),
    );
  }
}

/// A serif section title with an optional count, as used down the library.
class SectionTitle extends StatelessWidget {
  final String title;
  final int? count;
  final Widget? trailing;

  const SectionTitle(this.title, {super.key, this.count, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 12, 10),
      child: Row(
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineSmall),
          if (count != null) ...[
            const SizedBox(width: 10),
            CountBadge(count!),
          ],
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

/// An icon inside one of the expressive shapes, used for bookmark kinds and
/// history events.
class ShapedIcon extends StatelessWidget {
  final IconData icon;
  final ShapeBorder shape;
  final Color background;
  final Color foreground;
  final double size;

  const ShapedIcon({
    super.key,
    required this.icon,
    required this.shape,
    required this.background,
    required this.foreground,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: ShapeDecoration(color: background, shape: shape),
      child: Icon(icon, size: size * 0.48, color: foreground),
    );
  }
}
