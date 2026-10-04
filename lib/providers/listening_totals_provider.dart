import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'database_provider.dart';

/// Seconds listened in each book, keyed by book id.
///
/// Invalidated by the player each time it writes listening time, and only
/// re-queried while something on screen is watching it.
final bookListenTotalsProvider = FutureProvider<Map<String, int>>((ref) {
  return ref.watch(databaseServiceProvider).getBookListenTotals();
});

/// Seconds listened in each language, keyed by primary subtag.
final languageListenTotalsProvider = FutureProvider<Map<String, int>>((ref) {
  return ref.watch(databaseServiceProvider).getLanguageListenTotals();
});
