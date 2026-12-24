import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../providers/book_loader.dart';
import '../providers/database_provider.dart';
import '../providers/library_progress_provider.dart';
import '../providers/player_provider.dart';
import '../providers/recent_playback_provider.dart';
import 'player_screen.dart';

/// Opens the player on [book], loading it first if it is not the one
/// already in the player.
Future<void> openBookInPlayer(
  BuildContext context,
  WidgetRef ref,
  Book book, {
  bool play = false,
}) async {
  if (book.chapters.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('This book has no text to read aloud.')),
    );
    return;
  }
  final loading = loadBook(ref.read, book, play: play);
  // The route is pushed straight away; the player fills in once the book is
  // loaded, which keeps a tap feeling instant on a long book.
  unawaited(Navigator.of(context).push(playerRoute()));
  await loading;
}

/// The player slides up from the bottom, like a sheet being pulled open.
Route<void> playerRoute() {
  return PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 380),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, secondary) => const PlayerScreen(),
    transitionsBuilder: (context, animation, secondary, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(curved),
        child: child,
      );
    },
  );
}

/// Plays or pauses [book] without leaving the current screen.
Future<void> togglePlayback(WidgetRef ref, Book book) async {
  final state = ref.read(playerProvider);
  if (state.currentChapter?.bookId == book.id && state.isPlaying) {
    await ref.read(playerProvider.notifier).pause();
    return;
  }
  await loadBook(ref.read, book, play: true);
}

/// Records [book] as listened to the end.
Future<void> markFinished(WidgetRef ref, Book book) async {
  if (book.chapters.isEmpty) return;
  final last = book.chapters.last;

  if (isLoadedInPlayer(ref.read, book)) {
    await ref.read(playerProvider.notifier).finishBook();
  } else {
    await ref.read(databaseServiceProvider).savePlaybackState(
          book.id,
          last.id,
          0,
          last.textContent.length,
        );
  }
  ref.invalidate(libraryProgressProvider);
  ref.invalidate(recentPlaybackProvider);
}

/// Forgets the listening position, so [book] reads as not started.
Future<void> startOver(WidgetRef ref, Book book) async {
  if (book.chapters.isEmpty) return;

  if (isLoadedInPlayer(ref.read, book)) {
    // The player would write its position straight back; moving it to the
    // first sentence is the same thing from the listener's side.
    await ref.read(playerProvider.notifier).playChapter(
          book.chapters.first,
          forceRestart: true,
          autoPlay: false,
        );
  } else {
    await ref.read(databaseServiceProvider).clearPlaybackState(book.id);
  }
  ref.invalidate(libraryProgressProvider);
  ref.invalidate(recentPlaybackProvider);
}
