import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A colour scheme built from a book's cover, so each book's player and
/// library card carry its own colours.
///
/// Keyed by cover path and brightness. Null when the book has no cover or
/// the image cannot be decoded; callers then use the app's own scheme. That
/// fallback is the whole of the error handling: the colours are decoration,
/// and nothing the listener is doing depends on them.
final coverSchemeProvider =
    FutureProvider.family<ColorScheme?, (String?, Brightness)>(
        (ref, key) async {
  final (path, brightness) = key;
  if (path == null) return null;

  final file = File(path);
  if (!await file.exists()) return null;

  try {
    return await ColorScheme.fromImageProvider(
      // Colours are quantised from a thumbnail; decoding the full cover for
      // this would cost a frame or two on every book.
      provider: ResizeImage(FileImage(file), width: 96, height: 96),
      brightness: brightness,
    );
  } on Exception {
    return null;
  }
});
