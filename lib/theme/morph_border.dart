import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// A shape that morphs between a scalloped cookie (`t` = 0) and a rounded
/// square (`t` = 1).
///
/// [StarBorder] cannot interpolate into a rounded rectangle, so the play
/// button would snap between shapes. Both shapes here are described as a
/// radius at each angle around the centre, and a morph is just the blend of
/// the two radii, which animates smoothly through [ShapeDecoration.lerp].
class MorphBorder extends OutlinedBorder {
  /// 0 for the cookie, 1 for the rounded square.
  final double t;

  /// Number of scallops on the cookie.
  final int lobes;

  /// How deep the scallops cut in, as a fraction of the radius.
  final double depth;

  const MorphBorder({
    this.t = 0,
    this.lobes = 9,
    this.depth = 0.1,
    super.side,
  });

  static const int _samples = 180;

  /// Distance from the centre to a squircle of exponent four, which is close
  /// to a square with generously rounded corners. 1 on the axes.
  static double _squircle(double angle) {
    final c = math.pow(math.cos(angle).abs(), 4);
    final s = math.pow(math.sin(angle).abs(), 4);
    return 1 / math.pow(c + s, 0.25);
  }

  double _cookie(double angle) {
    return 1 - depth * (1 - math.cos(lobes * angle)) / 2;
  }

  Path _path(Rect rect) {
    final center = rect.center;
    final half = rect.shortestSide / 2;
    final path = Path();
    for (var i = 0; i <= _samples; i++) {
      // Rotated so a scallop points straight up, like a seal.
      final angle = i / _samples * 2 * math.pi - math.pi / 2;
      final radius = lerpDouble(_cookie(angle), _squircle(angle), t)! * half;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * radius;
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    return path..close();
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.strokeInset));

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.strokeInset);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none) return;
    canvas.drawPath(_path(rect), side.toPaint());
  }

  @override
  ShapeBorder scale(double t) => MorphBorder(
        t: this.t,
        lobes: lobes,
        depth: depth,
        side: side.scale(t),
      );

  @override
  MorphBorder copyWith({BorderSide? side, double? t}) => MorphBorder(
        t: t ?? this.t,
        lobes: lobes,
        depth: depth,
        side: side ?? this.side,
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is MorphBorder) {
      return MorphBorder(
        t: lerpDouble(a.t, this.t, t)!,
        lobes: lobes,
        depth: lerpDouble(a.depth, depth, t)!,
        side: BorderSide.lerp(a.side, side, t),
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is MorphBorder) {
      return MorphBorder(
        t: lerpDouble(this.t, b.t, t)!,
        lobes: b.lobes,
        depth: lerpDouble(depth, b.depth, t)!,
        side: BorderSide.lerp(side, b.side, t),
      );
    }
    return super.lerpTo(b, t);
  }

  @override
  bool operator ==(Object other) =>
      other is MorphBorder &&
      other.t == t &&
      other.lobes == lobes &&
      other.depth == depth &&
      other.side == side;

  @override
  int get hashCode => Object.hash(t, lobes, depth, side);
}
