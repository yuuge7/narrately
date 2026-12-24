import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:narrately/main.dart';
import 'package:narrately/providers/database_provider.dart';
import 'package:narrately/services/database_service.dart';
import 'package:narrately/models/book.dart';
import 'package:narrately/models/playback_event.dart';
import 'package:narrately/models/pronunciation.dart';
import 'package:narrately/models/shelf.dart';
import 'package:narrately/models/user_stats.dart';
import 'dart:typed_data';

class MockDatabaseService implements DatabaseService {
  @override
  Future<void> init() async {}
  
  @override
  Future<UserStats> getUserStats() async {
    return UserStats(
      lastListenedDate: DateTime.now().toIso8601String().split('T')[0],
    );
  }
  
  @override
  Future<UserStats> modifyUserStats(
    UserStats Function(UserStats current) change,
  ) async =>
      change(await getUserStats());
  
  @override
  Future<void> insertBook(Book book) async {}
  
  @override
  Future<void> setBookContentHash(String bookId, String contentHash) async {}

  @override
  Future<void> deleteBook(String bookId) async {}
  
  @override
  Future<List<Book>> getAllBooks() async => [];
  
  @override
  Future<void> setBookSpeed(String bookId, double? speed) async {}

  @override
  Future<void> savePlaybackState(
    String bookId,
    String chapterId,
    int chunkIndex,
    int charOffset,
  ) async {}

  @override
  Future<Map<String, Map<String, dynamic>>> getAllPlaybackStates() async => {};
  
  @override
  Future<Map<String, dynamic>?> getPlaybackState(String bookId) async => null;
  
  @override
  Future<Map<String, dynamic>?> getMostRecentPlayback() async => null;
  
  @override
  Future<void> saveListeningHistory(String dateStr, int seconds, bool goalReached) async {}
  
  @override
  Future<List<Map<String, dynamic>>> getListeningHistory(int limit) async => [];
  
  @override
  Future<void> addBookmark(
    String id,
    String bookId,
    String chapterId,
    int chunkIndex,
    int charOffset,
    String note, {
    String kind = 'bookmark',
    DateTime? createdAt,
  }) async {}

  @override
  Future<List<Map<String, dynamic>>> getBookmarks(String bookId) async => [];

  @override
  Future<void> updateBookmark(String id, String note, String kind) async {}

  @override
  Future<void> deleteBookmark(String id) async {}

  @override
  Future<void> addPlaybackEvent(PlaybackEvent event) async {}

  @override
  Future<List<PlaybackEvent>> getPlaybackEvents(String bookId) async => [];

  @override
  Future<void> clearPlaybackState(String bookId) async {}

  @override
  Future<void> setBookLanguage(String bookId, String? language) async {}

  @override
  Future<void> updateBookDetails(Book book) async {}

  @override
  Future<Map<String, String>> getSettings() async => {};

  @override
  Future<void> setSetting(String key, String value) async {}

  @override
  Future<List<Pronunciation>> getPronunciations() async => [];

  @override
  Future<void> savePronunciation(Pronunciation entry) async {}

  @override
  Future<void> deletePronunciation(String id) async {}

  @override
  Future<List<Shelf>> getShelves() async => [];

  @override
  Future<void> saveShelf(Shelf shelf) async {}

  @override
  Future<void> deleteShelf(String shelfId) async {}

  @override
  Future<Map<String, Set<String>>> getShelfBooks() async => {};

  @override
  Future<void> setBookShelves(String bookId, Set<String> shelfIds) async {}

  @override
  Future<void> addBookListenTime(
    String bookId,
    String dateStr,
    int seconds,
    String? language,
  ) async {}

  @override
  Future<Map<String, int>> getBookListenTotals() async => {};

  @override
  Future<Map<String, int>> getLanguageListenTotals() async => {};

  @override
  Future<int> getTotalListenedSeconds() async => 0;

  @override
  Future<Uint8List> exportBytes() async => Uint8List(0);

  @override
  Future<bool> looksLikeBackup(String path) async => false;

  @override
  Future<void> restoreFrom(String path) async {}

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('Library screen empty state smoke test', (WidgetTester tester) async {
    // Build our app and trigger a frame with mocked database.
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseServiceProvider.overrideWithValue(MockDatabaseService()),
      ],
      child: const NarratelyApp(),
    ));
    await tester.pumpAndSettle(); // Wait for database init

    // Verify that the empty state is displayed
    expect(find.text('Your library is empty'), findsOneWidget);
    expect(find.text('Import Books'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });
}
