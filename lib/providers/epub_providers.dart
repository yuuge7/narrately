import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/book.dart';
import '../services/book_parse_exception.dart';
import '../services/book_parser.dart';
import '../services/file_picker_service.dart';
import 'database_provider.dart';
import 'shelf_provider.dart';

final filePickerServiceProvider = Provider<FilePickerService>((ref) {
  return FilePickerService();
});

class LibraryState {
  final List<Book> books;
  final bool isImporting;
  final String? errorMessage;
  final bool isLoading;

  /// Progress line shown while a multi-file import runs.
  final String? importStatus;

  /// A one-off message about something that worked, shown as a snack bar.
  final String? noticeMessage;

  const LibraryState({
    this.books = const [],
    this.isImporting = false,
    this.errorMessage,
    this.isLoading = true,
    this.importStatus,
    this.noticeMessage,
  });

  LibraryState copyWith({
    List<Book>? books,
    bool? isImporting,
    String? errorMessage,
    bool? isLoading,
    String? importStatus,
    String? noticeMessage,
  }) {
    return LibraryState(
      books: books ?? this.books,
      isImporting: isImporting ?? this.isImporting,
      errorMessage: errorMessage ?? this.errorMessage,
      isLoading: isLoading ?? this.isLoading,
      importStatus: importStatus ?? this.importStatus,
      noticeMessage: noticeMessage ?? this.noticeMessage,
    );
  }

  /// copyWith cannot put a nullable field back to null, so clearing a message
  /// goes through its own constructor call.
  LibraryState withMessages({String? error, String? notice, String? status}) {
    return LibraryState(
      books: books,
      isImporting: isImporting,
      isLoading: isLoading,
      errorMessage: error,
      noticeMessage: notice,
      importStatus: status,
    );
  }

  LibraryState clearError() => withMessages(notice: noticeMessage);

  LibraryState clearNotice() => withMessages(error: errorMessage);
}

/// The progress shown on the library cards is not refreshed from here.
/// `libraryProgressProvider` watches the list of books, so it recomputes
/// whenever a book is added or removed; invalidating it as well is a
/// provider reaching back into its own dependent, which Riverpod rejects in
/// debug builds and which used to replace the "Imported 3 books" notice with
/// a circular-dependency error.
class LibraryNotifier extends Notifier<LibraryState> {
  @override
  LibraryState build() {
    _init();
    return const LibraryState();
  }

  /// False, with the reason in [LibraryState.errorMessage], when the books
  /// could not be read.
  Future<bool> _init() async {
    try {
      final db = ref.read(databaseServiceProvider);
      await db.init();
      final books = await db.getAllBooks();
      if (!ref.mounted) return false;
      state = state.copyWith(books: books, isLoading: false);
      return true;
    } catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Your library could not be opened: ${describeError(e)}',
      );
      return false;
    }
  }

  /// Reloads everything from the database. Used after a backup is restored,
  /// where the books on disk have nothing to do with the ones in memory.
  Future<bool> reload() {
    state = const LibraryState();
    return _init();
  }

  /// Lets the user pick books without importing them yet, so they can be
  /// reviewed first. Empty when the picker is cancelled or fails; a failure
  /// is reported through [LibraryState.errorMessage].
  Future<List<String>> pickBookFiles() async {
    try {
      return await ref.read(filePickerServiceProvider).pickBookFiles();
    } catch (e) {
      state = state.withMessages(error: describeError(e));
      return const [];
    }
  }

  /// Whether a folder can be walked for books. See
  /// [FilePickerService.hasFolderAccess] for why this is a separate question
  /// from picking files.
  Future<bool> hasFolderAccess() =>
      ref.read(filePickerServiceProvider).hasFolderAccess();

  Future<bool> requestFolderAccess() =>
      ref.read(filePickerServiceProvider).requestFolderAccess();

  /// Lets the user choose a folder and lists every book in it, subfolders
  /// included. Null when cancelled or when nothing was found; the second is
  /// reported through [LibraryState.errorMessage].
  Future<List<String>?> findBooksInFolder() async {
    state = state
        .withMessages(status: 'Looking for books…')
        .copyWith(isImporting: true);

    try {
      final folder =
          await ref.read(filePickerServiceProvider).pickBookFolder();
      if (folder == null) {
        state = state.withMessages().copyWith(isImporting: false);
        return null;
      }

      final paths = await compute(findBookFiles, folder);
      if (paths.isEmpty) {
        state = state
            .withMessages(
              error: 'No EPUB, PDF or text files were found in that folder.',
            )
            .copyWith(isImporting: false);
        return null;
      }

      state = state.withMessages().copyWith(isImporting: false);
      return paths;
    } catch (e) {
      state = state
          .withMessages(error: describeError(e))
          .copyWith(isImporting: false);
      return null;
    }
  }

  /// Which of [paths] hold a book that is already in the library.
  ///
  /// Only a hint for the review screen: if the files cannot be read here,
  /// nothing is marked, and the import itself reports what went wrong.
  Future<Set<String>> alreadyInLibrary(List<String> paths) async {
    try {
      final hashes = await _fingerprintAndBackfill(paths);
      return {
        for (final path in paths)
          if (hashes[path] case final hash? when _bookWithHash(hash) != null)
            path,
      };
    } catch (e) {
      debugPrint('Could not check for duplicates: $e');
      return const {};
    }
  }

  /// Imports the books the user confirmed on the review screen.
  Future<void> importPaths(List<String> paths) async {
    state = state
        .withMessages(status: 'Reading files…')
        .copyWith(isImporting: true);
    await _importPaths(paths);
  }

  /// Fingerprints worked out while the import was being reviewed, so the
  /// files are not read twice.
  final Map<String, String> _knownHashes = {};

  /// Each file is handled on its own: one unreadable PDF in a selection of six
  /// no longer aborts the other five, and the result says what happened to
  /// each group.
  Future<void> _importPaths(List<String> paths) async {
    try {
      if (paths.isEmpty) {
        state = state.withMessages().copyWith(isImporting: false);
        return;
      }

      final fingerprints = await _fingerprintAndBackfill(paths);
      final appDocsDir = await getApplicationDocumentsDirectory();
      final db = ref.read(databaseServiceProvider);

      var imported = 0;
      final skipped = <String>[];
      final failed = <String>[];

      for (var i = 0; i < paths.length; i++) {
        final path = paths[i];
        final name = p.basename(path);

        if (paths.length > 1) {
          state = state.copyWith(
            importStatus: 'Importing ${i + 1} of ${paths.length}: $name',
          );
        }

        final fingerprint = fingerprints[path];
        if (fingerprint == null) {
          failed.add(name);
          continue;
        }

        final existing = _bookWithHash(fingerprint);
        if (existing != null) {
          skipped.add(existing.title);
          continue;
        }

        try {
          // Reading and parsing run on a background isolate so the import stays
          // responsive; see parseBookFile.
          final parsed = await compute(
            parseBookFile,
            ParseRequest(filePath: path, appDocsDir: appDocsDir.path),
          );

          final book = parsed.copyWith(contentHash: fingerprint);
          await db.insertBook(book);
          state = state.copyWith(books: [...state.books, book]);
          imported++;
        } catch (e) {
          failed.add('$name — ${describeError(e)}');
        }
      }

      _knownHashes.clear();
      state = state.withMessages(
        notice: _successSummary(imported, skipped),
        error: _failureSummary(failed),
      ).copyWith(isImporting: false);
    } catch (e) {
      state = state
          .withMessages(error: describeError(e))
          .copyWith(isImporting: false);
    }
  }

  String? _successSummary(int imported, List<String> skipped) {
    final parts = <String>[];
    if (imported == 1) {
      parts.add('Imported 1 book');
    } else if (imported > 1) {
      parts.add('Imported $imported books');
    }

    if (skipped.length == 1) {
      parts.add('"${skipped.first}" was already in your library');
    } else if (skipped.length > 1) {
      parts.add('${skipped.length} were already in your library');
    }

    if (parts.isEmpty) return null;
    return '${parts.join('. ')}.';
  }

  String? _failureSummary(List<String> failed) {
    if (failed.isEmpty) return null;
    if (failed.length == 1) return failed.first;
    return '${failed.length} files could not be imported:\n${failed.join('\n')}';
  }

  /// Fingerprints the files being imported, and in the same background pass
  /// fills in the fingerprint of any book that predates the column.
  ///
  /// A path that could not be read is simply absent from the result. A legacy
  /// book whose cached source file is gone keeps its null hash and cannot be
  /// matched.
  Future<Map<String, String>> _fingerprintAndBackfill(
    List<String> paths,
  ) async {
    final legacy =
        state.books.where((b) => b.contentHash == null).toList(growable: false);

    final unknown = [
      for (final path in paths)
        if (!_knownHashes.containsKey(path)) path,
    ];
    final hashes = {
      for (final path in paths) path: ?_knownHashes[path],
      ...await compute(
        fingerprintFiles,
        <String>[...unknown, ...legacy.map((b) => b.filePath)],
      ),
    };
    for (final path in paths) {
      final hash = hashes[path];
      if (hash != null) _knownHashes[path] = hash;
    }

    final db = ref.read(databaseServiceProvider);
    for (final book in legacy) {
      final hash = hashes[book.filePath];
      if (hash == null) continue;
      await db.setBookContentHash(book.id, hash);
      _replaceBook(book.copyWith(contentHash: hash));
    }

    return hashes;
  }

  Book? _bookWithHash(String fingerprint) {
    for (final book in state.books) {
      if (book.contentHash == fingerprint) return book;
    }
    return null;
  }

  void _replaceBook(Book updated) {
    state = state.copyWith(
      books: [
        for (final book in state.books)
          if (book.id == updated.id) updated else book,
      ],
    );
  }

  /// Records the language a book turned out to be in, so the right voice is
  /// chosen without detecting it again.
  Future<void> setBookLanguage(String bookId, String language) async {
    await ref.read(databaseServiceProvider).setBookLanguage(bookId, language);

    for (final book in state.books) {
      if (book.id == bookId) {
        _replaceBook(book.copyWith(language: language));
        return;
      }
    }
  }

  /// Saves edits to a book's title, author, language and cover.
  ///
  /// [newCoverSource] is an image the user picked; it is copied into the
  /// app's storage and the cover it replaces is deleted. Returns false, with
  /// the reason in [LibraryState.errorMessage], when the edit could not be
  /// saved.
  Future<bool> updateBookDetails(
    Book book, {
    required String title,
    required String author,
    required String? language,
    String? newCoverSource,
  }) async {
    try {
      var coverPath = book.coverImagePath;
      if (newCoverSource != null) {
        final appDocsDir = await getApplicationDocumentsDirectory();
        coverPath = await compute(
          saveCoverImage,
          CoverRequest(sourcePath: newCoverSource, appDocsDir: appDocsDir.path),
        );
      }

      final updated = book.withDetails(
        title: title.trim().isEmpty ? book.title : title.trim(),
        author: author.trim().isEmpty ? 'Unknown Author' : author.trim(),
        language: language,
        coverImagePath: coverPath,
      );

      await ref.read(databaseServiceProvider).updateBookDetails(updated);
      _replaceBook(updated);

      final oldCover = book.coverImagePath;
      if (oldCover != null && oldCover != coverPath) {
        try {
          await File(oldCover).delete();
        } on FileSystemException {
          // Already gone, which is what was wanted.
        }
      }
      return true;
    } catch (e) {
      state = state.copyWith(
        errorMessage: 'Could not save the changes: ${describeError(e)}',
      );
      return false;
    }
  }

  /// Remembers the narration speed chosen while this book was open.
  Future<void> setBookSpeed(String bookId, double speed) async {
    final db = ref.read(databaseServiceProvider);
    await db.setBookSpeed(bookId, speed);

    for (final book in state.books) {
      if (book.id == bookId) {
        _replaceBook(book.copyWith(playbackSpeed: speed));
        return;
      }
    }
  }

  /// Returns false, with the reason in [LibraryState.errorMessage], when the
  /// book could not be deleted.
  Future<bool> deleteBook(String bookId) async {
    try {
      final db = ref.read(databaseServiceProvider);
      await db.deleteBook(bookId);

      final currentBooks = List<Book>.from(state.books);
      currentBooks.removeWhere((b) => b.id == bookId);
      state = state.copyWith(books: currentBooks);
      ref.read(shelfProvider.notifier).forgetBook(bookId);
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to delete book: ${describeError(e)}');
      return false;
    }
  }

  void dismissError() {
    state = state.clearError();
  }

  void dismissNotice() {
    state = state.clearNotice();
  }
}

final libraryProvider = NotifierProvider<LibraryNotifier, LibraryState>(() {
  return LibraryNotifier();
});
