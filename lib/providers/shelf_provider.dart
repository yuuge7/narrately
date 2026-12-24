import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/shelf.dart';
import 'database_provider.dart';

class ShelfState {
  final List<Shelf> shelves;

  /// Book ids on each shelf, keyed by shelf id.
  final Map<String, Set<String>> books;

  const ShelfState({this.shelves = const [], this.books = const {}});

  Set<String> booksOn(String shelfId) => books[shelfId] ?? const {};

  /// Ids of the shelves [bookId] sits on.
  Set<String> shelvesOf(String bookId) {
    return {
      for (final entry in books.entries)
        if (entry.value.contains(bookId)) entry.key,
    };
  }
}

class ShelfNotifier extends Notifier<ShelfState> {
  @override
  ShelfState build() {
    _load();
    return const ShelfState();
  }

  Future<void> _load() async {
    final db = ref.read(databaseServiceProvider);
    final shelves = await db.getShelves();
    final books = await db.getShelfBooks();
    if (!ref.mounted) return;
    state = ShelfState(shelves: shelves, books: books);
  }

  /// Returns the existing shelf when one already has this name, so tapping
  /// "new shelf" twice with the same name does not leave two of them.
  Future<Shelf?> create(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;

    for (final shelf in state.shelves) {
      if (shelf.name.toLowerCase() == trimmed.toLowerCase()) return shelf;
    }

    final shelf = Shelf(id: const Uuid().v4(), name: trimmed);
    await ref.read(databaseServiceProvider).saveShelf(shelf);
    state = ShelfState(shelves: [...state.shelves, shelf], books: state.books);
    return shelf;
  }

  Future<void> rename(String shelfId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;

    final renamed = Shelf(id: shelfId, name: trimmed);
    await ref.read(databaseServiceProvider).saveShelf(renamed);
    state = ShelfState(
      shelves: [
        for (final shelf in state.shelves)
          if (shelf.id == shelfId) renamed else shelf,
      ],
      books: state.books,
    );
  }

  /// Removes the shelf. The books that were on it stay in the library.
  Future<void> delete(String shelfId) async {
    await ref.read(databaseServiceProvider).deleteShelf(shelfId);
    state = ShelfState(
      shelves: state.shelves.where((s) => s.id != shelfId).toList(),
      books: {
        for (final entry in state.books.entries)
          if (entry.key != shelfId) entry.key: entry.value,
      },
    );
  }

  Future<void> setBookShelves(String bookId, Set<String> shelfIds) async {
    final books = <String, Set<String>>{};
    for (final shelf in state.shelves) {
      final members = {...state.booksOn(shelf.id)}..remove(bookId);
      if (shelfIds.contains(shelf.id)) members.add(bookId);
      if (members.isNotEmpty) books[shelf.id] = members;
    }
    // Before the write, so a second box ticked right after the first starts
    // from what the first one chose.
    state = ShelfState(shelves: state.shelves, books: books);
    try {
      await ref.read(databaseServiceProvider).setBookShelves(bookId, shelfIds);
    } catch (_) {
      await _load();
      rethrow;
    }
  }

  /// Drops a deleted book from every shelf in memory. The database rows go
  /// with the book.
  void forgetBook(String bookId) {
    state = ShelfState(
      shelves: state.shelves,
      books: {
        for (final entry in state.books.entries)
          entry.key: {...entry.value}..remove(bookId),
      },
    );
  }
}

final shelfProvider = NotifierProvider<ShelfNotifier, ShelfState>(() {
  return ShelfNotifier();
});
