import 'package:flutter/material.dart';

import 'morph_border.dart';

/// The expressive shapes the app uses for its play buttons, badges and
/// bookmark markers. All built from [StarBorder], which can morph into a
/// rounded rectangle or a circle, so a shape change can be animated.

/// Scalloped "cookie": the play button while paused.
const OutlinedBorder cookieShape = StarBorder(
  points: 9,
  innerRadiusRatio: 0.84,
  pointRounding: 0.5,
  valleyRounding: 0.5,
);

/// Softer, many-lobed cookie, for small badges and avatars.
const OutlinedBorder softCookieShape = StarBorder(
  points: 12,
  innerRadiusRatio: 0.9,
  pointRounding: 0.5,
  valleyRounding: 0.5,
);

/// Four-leaf clover.
const OutlinedBorder cloverShape = StarBorder(
  points: 4,
  innerRadiusRatio: 0.66,
  pointRounding: 0.7,
  valleyRounding: 0.3,
);

/// Six-petal flower.
const OutlinedBorder flowerShape = StarBorder(
  points: 6,
  innerRadiusRatio: 0.76,
  pointRounding: 0.65,
  valleyRounding: 0.35,
);

/// Hexagon with softened corners.
const OutlinedBorder hexagonShape = StarBorder.polygon(
  sides: 6,
  pointRounding: 0.35,
);

/// The play button while paused (a cookie) and while playing (a rounded
/// square). [MorphBorder] animates between the two.
const MorphBorder pausedButtonShape = MorphBorder(t: 0);
const MorphBorder playingButtonShape = MorphBorder(t: 1);
