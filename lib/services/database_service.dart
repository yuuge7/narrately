import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/book.dart';
import '../models/chapter.dart';
import '../models/playback_event.dart';
import '../models/pronunciation.dart';
import '../models/shelf.dart';
import '../models/user_stats.dart';
import 'book_parse_exception.dart';

class DatabaseService {
  static const int _schemaVersion = 11;

  /// History kept per book. Older events are pruned as new ones arrive.
  static const int _eventsPerBook = 400;

  /// Longest chapter text, in bytes, read in the same query as the rest of
  /// the row. Android hands rows over through a window of about 2 MB and
  /// refuses one that does not fit, so longer texts are read in slices.
  static const int _inlineTextBytes = 512 * 1024;

  Database? _db;
  Future<Database>? _opening;

  Future<void> init() async {
    await _database;
  }

  /// Every public method funnels through here, so a call that arrives before
  /// [init] finishes waits for the same open instead of racing a second one.
  Future<Database> get _database {
    final db = _db;
    if (db != null) return Future.value(db);

    return _opening ??= _open().catchError((Object e) {
      _opening = null;
      throw e;
    });
  }

  Future<Database> _open() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'narrately.db');
    await _recoverInterruptedRestore(path);

    final db = await _openAt(path);
    _db = db;
    return db;
  }

  /// Opens the database at [path], creating or upgrading its tables.
  Future<Database> _openAt(String path) {
    return openDatabase(
      path,
      version: _schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // Migrations are written to be idempotent: any table or column that is
        // already present is left alone. Older builds shipped an `else if`
        // chain that could re-add an existing column and abort the upgrade,
        // so existing installs may be on any mix of these steps.
        await _createTables(db);
        await _addMissingColumns(db);
      },
    );
  }

  Future<void> _createTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS books (
        id TEXT PRIMARY KEY,
        title TEXT,
        author TEXT,
        file_path TEXT,
        cover_image_path TEXT,
        content_hash TEXT,
        language TEXT,
        playback_speed REAL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS chapters (
        id TEXT PRIMARY KEY,
        book_id TEXT,
        chapter_index INTEGER,
        title TEXT,
        text_content TEXT,
        word_count INTEGER,
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_chapters_book ON chapters (book_id)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS playback_state (
        book_id TEXT PRIMARY KEY,
        last_chapter_id TEXT,
        last_position_words INTEGER,
        last_position_chars INTEGER,
        updated_at INTEGER,
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_stats (
        id INTEGER PRIMARY KEY,
        current_streak INTEGER,
        longest_streak INTEGER,
        last_listened_date TEXT,
        seconds_listened_today INTEGER,
        daily_goal_seconds INTEGER,
        goal_reached_today INTEGER,
        preferred_speed REAL,
        preferred_pitch REAL,
        preferred_voice_name TEXT,
        preferred_voice_locale TEXT,
        theme_mode TEXT,
        preferred_font_size REAL DEFAULT 18.0,
        library_sort TEXT DEFAULT 'added'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS listening_history (
        date TEXT PRIMARY KEY,
        seconds INTEGER DEFAULT 0,
        goal_reached INTEGER DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS bookmarks (
        id TEXT PRIMARY KEY,
        book_id TEXT,
        chapter_id TEXT,
        chunk_index INTEGER,
        char_offset INTEGER,
        note TEXT,
        created_at TEXT,
        kind TEXT DEFAULT 'bookmark',
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bookmarks_book ON bookmarks (book_id)',
    );

    // One row per setting. `user_stats` is a single row that two notifiers
    // rewrite whole, so narration settings are kept out of it.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS pronunciations (
        id TEXT PRIMARY KEY,
        pattern TEXT,
        replacement TEXT,
        language TEXT,
        case_sensitive INTEGER DEFAULT 0,
        created_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS shelves (
        id TEXT PRIMARY KEY,
        name TEXT,
        created_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_shelves (
        book_id TEXT,
        shelf_id TEXT,
        PRIMARY KEY (book_id, shelf_id),
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE,
        FOREIGN KEY (shelf_id) REFERENCES shelves (id) ON DELETE CASCADE
      )
    ''');

    // Deliberately not tied to `books`: time spent on a book that was later
    // deleted still counts towards the totals.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_listening (
        book_id TEXT,
        date TEXT,
        seconds INTEGER DEFAULT 0,
        language TEXT,
        PRIMARY KEY (book_id, date)
      )
    ''');

    // Plays, pauses, sleep timers: the listening history shown beside the
    // bookmarks, so a listener who dozed off can find where they were.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playback_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id TEXT,
        chapter_id TEXT,
        char_offset INTEGER,
        kind TEXT,
        created_at INTEGER,
        FOREIGN KEY (book_id) REFERENCES books (id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playback_events_book '
      'ON playback_events (book_id, created_at)',
    );
  }

  Future<void> _addMissingColumns(Database db) async {
    await _addColumn(db, 'user_stats', 'preferred_speed', 'REAL');
    await _addColumn(db, 'user_stats', 'preferred_pitch', 'REAL');
    await _addColumn(db, 'user_stats', 'preferred_voice_name', 'TEXT');
    await _addColumn(db, 'user_stats', 'preferred_voice_locale', 'TEXT');
    await _addColumn(db, 'user_stats', 'theme_mode', "TEXT DEFAULT 'system'");
    await _addColumn(db, 'user_stats', 'preferred_font_size', 'REAL DEFAULT 18.0');
    await _addColumn(db, 'playback_state', 'updated_at', 'INTEGER DEFAULT 0');
    await _addColumn(db, 'books', 'content_hash', 'TEXT');
    await _addColumn(db, 'books', 'language', 'TEXT');
    await _addColumn(db, 'books', 'playback_speed', 'REAL');
    await _addColumn(db, 'playback_state', 'last_position_chars', 'INTEGER');
    await _addColumn(db, 'user_stats', 'library_sort', "TEXT DEFAULT 'added'");
    await _addColumn(db, 'bookmarks', 'char_offset', 'INTEGER');
    await _addColumn(db, 'bookmarks', 'kind', "TEXT DEFAULT 'bookmark'");
  }

  Future<void> _addColumn(
    Database db,
    String table,
    String column,
    String type,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    final existing = info.map((row) => row['name'] as String).toSet();
    if (existing.contains(column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  Future<UserStats> getUserStats() async {
    return _readUserStats(await _database);
  }

  Future<UserStats> _readUserStats(DatabaseExecutor db) async {
    final maps = await db.query('user_stats', where: 'id = 1');
    if (maps.isNotEmpty) return UserStats.fromMap(maps.first);

    final defaultStats = UserStats(
      lastListenedDate: DateTime.now().toIso8601String().split('T')[0],
    );
    // On a fresh install the stats and the player both ask at launch, and
    // both find no row. The second insert must not fail on the first one's
    // row, so it is ignored and the row that won is read back.
    await db.insert(
      'user_stats',
      defaultStats.toMap(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    final created = await db.query('user_stats', where: 'id = 1');
    return created.isEmpty ? defaultStats : UserStats.fromMap(created.first);
  }

  /// Applies [change] to the stats row and returns what was stored.
  ///
  /// The row is written whole and two notifiers write it, so the read and the
  /// write happen in one transaction. With a gap between them, a voice picked
  /// while listening time was being saved was put back to the old one.
  Future<UserStats> modifyUserStats(
    UserStats Function(UserStats current) change,
  ) async {
    final db = await _database;
    return db.transaction((txn) async {
      final updated = change(await _readUserStats(txn));
      await txn.insert(
        'user_stats',
        updated.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return updated;
    });
  }

  Future<void> insertBook(Book book) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.insert(
        'books',
        book.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final chapter in book.chapters) {
        await txn.insert(
          'chapters',
          chapter.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  /// Fills in the fingerprint of a book that predates it, so it takes part in
  /// duplicate detection from then on.
  Future<void> setBookContentHash(String bookId, String contentHash) async {
    final db = await _database;
    await db.update(
      'books',
      {'content_hash': contentHash},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  /// Stores the narration speed chosen for one book. Null clears the override
  /// and puts the book back on the global default.
  Future<void> setBookSpeed(String bookId, double? speed) async {
    final db = await _database;
    await db.update(
      'books',
      {'playback_speed': speed},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  /// Stores the language a book is narrated in. Null puts it back to unknown,
  /// which lets the next playback detect it from the text again.
  Future<void> setBookLanguage(String bookId, String? language) async {
    final db = await _database;
    await db.update(
      'books',
      {'language': language},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  /// Saves the details the user can edit by hand. Chapters are left alone.
  Future<void> updateBookDetails(Book book) async {
    final db = await _database;
    await db.update(
      'books',
      {
        'title': book.title,
        'author': book.author,
        'language': book.language,
        'cover_image_path': book.coverImagePath,
      },
      where: 'id = ?',
      whereArgs: [book.id],
    );
  }

  Future<void> deleteBook(String bookId) async {
    final db = await _database;

    // First, let's get the book so we can delete its cover image file if it exists
    final List<Map<String, dynamic>> maps = await db.query(
      'books',
      where: 'id = ?',
      whereArgs: [bookId],
    );

    if (maps.isNotEmpty) {
      final coverPath = maps.first['cover_image_path'] as String?;
      if (coverPath != null) {
        try {
          final file = File(coverPath);
          if (await file.exists()) {
            await file.delete();
          }
        } catch (e) {
          // Ignore file deletion errors
        }
      }
    }

    // Foreign keys are on, but older rows may predate that, so delete the
    // children explicitly rather than relying on the cascade.
    await db.transaction((txn) async {
      await txn.delete('bookmarks', where: 'book_id = ?', whereArgs: [bookId]);
      await txn.delete('playback_events', where: 'book_id = ?', whereArgs: [bookId]);
      await txn.delete('book_shelves', where: 'book_id = ?', whereArgs: [bookId]);
      await txn.delete('playback_state', where: 'book_id = ?', whereArgs: [bookId]);
      await txn.delete('chapters', where: 'book_id = ?', whereArgs: [bookId]);
      await txn.delete('books', where: 'id = ?', whereArgs: [bookId]);
    });
  }

  Future<List<Book>> getAllBooks() async {
    final db = await _database;
    // The library's default order is the order books were added in, which is
    // what the row id records.
    final bookMaps = await db.query('books', orderBy: 'rowid ASC');

    final books = <Book>[];
    for (final bookMap in bookMaps) {
      final rows = await db.rawQuery(
        'SELECT id, book_id, chapter_index, title, word_count, '
        'CASE WHEN length(CAST(text_content AS BLOB)) <= $_inlineTextBytes '
        'THEN text_content END AS text_content, '
        'length(CAST(text_content AS BLOB)) AS text_bytes '
        'FROM chapters WHERE book_id = ? ORDER BY chapter_index ASC',
        [bookMap['id']],
      );

      final chapters = <Chapter>[];
      for (final row in rows) {
        final text = row['text_content'] as String? ??
            await _readLongText(
              db,
              row['id'] as String,
              (row['text_bytes'] as int?) ?? 0,
            );
        chapters.add(Chapter.fromMap({...row, 'text_content': text}));
      }
      books.add(Book.fromMap(bookMap, chapters: chapters));
    }

    return books;
  }

  /// Reads the text of one chapter in slices small enough for Android's
  /// cursor window.
  ///
  /// The slices are bytes rather than characters: `substr` on text has to
  /// count characters from the start every time, and a slice boundary inside
  /// a character does not matter when they are only decoded once joined.
  Future<String> _readLongText(Database db, String chapterId, int length) async {
    final bytes = BytesBuilder(copy: false);
    for (var start = 1; start <= length; start += _inlineTextBytes) {
      final rows = await db.rawQuery(
        'SELECT substr(CAST(text_content AS BLOB), $start, $_inlineTextBytes) '
        'AS part FROM chapters WHERE id = ?',
        [chapterId],
      );
      if (rows.isEmpty) break;
      bytes.add(rows.first['part'] as Uint8List);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  Future<void> savePlaybackState(
    String bookId,
    String chapterId,
    int chunkIndex,
    int charOffset,
  ) async {
    final db = await _database;
    await db.insert(
      'playback_state',
      {
        'book_id': bookId,
        'last_chapter_id': chapterId,
        'last_position_words': chunkIndex,
        'last_position_chars': charOffset,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getPlaybackState(String bookId) async {
    final db = await _database;
    final List<Map<String, dynamic>> result = await db.query(
      'playback_state',
      where: 'book_id = ?',
      whereArgs: [bookId],
    );

    if (result.isNotEmpty) {
      return result.first;
    }
    return null;
  }

  /// Every book's saved position, keyed by book id. Used to draw progress on
  /// the library cards without a query per card.
  Future<Map<String, Map<String, dynamic>>> getAllPlaybackStates() async {
    final db = await _database;
    final rows = await db.query('playback_state');
    return {
      for (final row in rows) row['book_id'] as String: row,
    };
  }

  Future<Map<String, dynamic>?> getMostRecentPlayback() async {
    final db = await _database;
    final List<Map<String, dynamic>> result = await db.query(
      'playback_state',
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (result.isNotEmpty) return result.first;
    return null;
  }

  Future<void> saveListeningHistory(String dateStr, int seconds, bool goalReached) async {
    final db = await _database;
    await db.insert(
      'listening_history',
      {
        'date': dateStr,
        'seconds': seconds,
        'goal_reached': goalReached ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getListeningHistory(int limit) async {
    final db = await _database;
    return await db.query(
      'listening_history',
      orderBy: 'date DESC',
      limit: limit,
    );
  }

  Future<void> addBookmark(
    String id,
    String bookId,
    String chapterId,
    int chunkIndex,
    int charOffset,
    String note, {
    String kind = 'bookmark',
    DateTime? createdAt,
  }) async {
    final db = await _database;
    await db.insert(
      'bookmarks',
      {
        'id': id,
        'book_id': bookId,
        'chapter_id': chapterId,
        'chunk_index': chunkIndex,
        'char_offset': charOffset,
        'note': note,
        'kind': kind,
        'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Renames a bookmark or changes what kind it is. Its place is left alone.
  Future<void> updateBookmark(String id, String note, String kind) async {
    final db = await _database;
    await db.update(
      'bookmarks',
      {'note': note, 'kind': kind},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, dynamic>>> getBookmarks(String bookId) async {
    final db = await _database;
    return await db.query(
      'bookmarks',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'created_at DESC',
    );
  }

  Future<void> deleteBookmark(String id) async {
    final db = await _database;
    await db.delete('bookmarks', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------- playback events

  /// Records one event and trims the book's history to [_eventsPerBook].
  Future<void> addPlaybackEvent(PlaybackEvent event) async {
    final db = await _database;
    await db.insert('playback_events', event.toMap());
    await db.rawDelete(
      'DELETE FROM playback_events WHERE book_id = ? AND id NOT IN '
      '(SELECT id FROM playback_events WHERE book_id = ? '
      'ORDER BY created_at DESC, id DESC LIMIT ?)',
      [event.bookId, event.bookId, _eventsPerBook],
    );
  }

  /// Newest first.
  Future<List<PlaybackEvent>> getPlaybackEvents(String bookId) async {
    final db = await _database;
    final rows = await db.query(
      'playback_events',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'created_at DESC, id DESC',
    );
    return [
      for (final row in rows) ?PlaybackEvent.fromMap(row),
    ];
  }

  /// Forgets where the listener is in a book, so it reads as not started.
  Future<void> clearPlaybackState(String bookId) async {
    final db = await _database;
    await db.delete(
      'playback_state',
      where: 'book_id = ?',
      whereArgs: [bookId],
    );
  }

  // ----------------------------------------------------------------- settings

  Future<Map<String, String>> getSettings() async {
    final db = await _database;
    final rows = await db.query('settings');
    return {
      for (final row in rows)
        row['key'] as String: (row['value'] as String?) ?? '',
    };
  }

  Future<void> setSetting(String key, String value) async {
    final db = await _database;
    await db.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ----------------------------------------------------------- pronunciations

  Future<List<Pronunciation>> getPronunciations() async {
    final db = await _database;
    final rows = await db.query('pronunciations', orderBy: 'created_at ASC');
    return rows.map(Pronunciation.fromMap).toList();
  }

  Future<void> savePronunciation(Pronunciation entry) async {
    final db = await _database;
    final existing = await db.query(
      'pronunciations',
      columns: ['created_at'],
      where: 'id = ?',
      whereArgs: [entry.id],
    );
    // Editing an entry must not move it to the end of the list.
    final createdAt = existing.isNotEmpty
        ? existing.first['created_at'] as String?
        : null;

    await db.insert(
      'pronunciations',
      {
        ...entry.toMap(),
        'created_at': createdAt ?? DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deletePronunciation(String id) async {
    final db = await _database;
    await db.delete('pronunciations', where: 'id = ?', whereArgs: [id]);
  }

  // ------------------------------------------------------------------ shelves

  Future<List<Shelf>> getShelves() async {
    final db = await _database;
    final rows = await db.query('shelves', orderBy: 'created_at ASC');
    return rows.map(Shelf.fromMap).toList();
  }

  /// Inserts a shelf, or renames it when the id is already there.
  Future<void> saveShelf(Shelf shelf) async {
    final db = await _database;
    final updated = await db.update(
      'shelves',
      {'name': shelf.name},
      where: 'id = ?',
      whereArgs: [shelf.id],
    );
    if (updated > 0) return;

    await db.insert('shelves', {
      ...shelf.toMap(),
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<void> deleteShelf(String shelfId) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete(
        'book_shelves',
        where: 'shelf_id = ?',
        whereArgs: [shelfId],
      );
      await txn.delete('shelves', where: 'id = ?', whereArgs: [shelfId]);
    });
  }

  /// The books on each shelf, keyed by shelf id.
  Future<Map<String, Set<String>>> getShelfBooks() async {
    final db = await _database;
    final rows = await db.query('book_shelves');
    final result = <String, Set<String>>{};
    for (final row in rows) {
      result
          .putIfAbsent(row['shelf_id'] as String, () => <String>{})
          .add(row['book_id'] as String);
    }
    return result;
  }

  /// Puts [bookId] on exactly the shelves in [shelfIds].
  Future<void> setBookShelves(String bookId, Set<String> shelfIds) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete(
        'book_shelves',
        where: 'book_id = ?',
        whereArgs: [bookId],
      );
      for (final shelfId in shelfIds) {
        await txn.insert(
          'book_shelves',
          {'book_id': bookId, 'shelf_id': shelfId},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  // ------------------------------------------------------- per-book listening

  /// Adds [seconds] to what was listened to in [bookId] on [dateStr].
  Future<void> addBookListenTime(
    String bookId,
    String dateStr,
    int seconds,
    String? language,
  ) async {
    final db = await _database;

    // Update, then insert if there was nothing to update. `INSERT ... ON
    // CONFLICT DO UPDATE` would be one statement, but it needs SQLite 3.24
    // and the system library is older than that up to Android 10.
    await db.transaction((txn) async {
      final updated = await txn.rawUpdate(
        'UPDATE book_listening '
        'SET seconds = seconds + ?, language = COALESCE(?, language) '
        'WHERE book_id = ? AND date = ?',
        [seconds, language, bookId, dateStr],
      );
      if (updated > 0) return;

      await txn.insert('book_listening', {
        'book_id': bookId,
        'date': dateStr,
        'seconds': seconds,
        'language': language,
      });
    });
  }

  /// Total seconds listened per book, for every book ever played.
  Future<Map<String, int>> getBookListenTotals() async {
    final db = await _database;
    final rows = await db.rawQuery(
      'SELECT book_id, SUM(seconds) AS total FROM book_listening '
      'GROUP BY book_id',
    );
    return {
      for (final row in rows)
        row['book_id'] as String: (row['total'] as int?) ?? 0,
    };
  }

  /// Total seconds listened per language. Rows with no language are left
  /// out: an unknown language is not a language.
  Future<Map<String, int>> getLanguageListenTotals() async {
    final db = await _database;
    final rows = await db.rawQuery(
      'SELECT language, SUM(seconds) AS total FROM book_listening '
      'WHERE language IS NOT NULL GROUP BY language',
    );
    return {
      for (final row in rows)
        row['language'] as String: (row['total'] as int?) ?? 0,
    };
  }

  /// Every second ever recorded, across all days.
  Future<int> getTotalListenedSeconds() async {
    final db = await _database;
    final rows = await db.rawQuery(
      'SELECT SUM(seconds) AS total FROM listening_history',
    );
    if (rows.isEmpty) return 0;
    return (rows.first['total'] as int?) ?? 0;
  }

  /// The whole database as a file, for a backup the user keeps.
  ///
  /// sqflite runs in WAL mode, so recent writes live in `narrately.db-wal`
  /// rather than in the database file. Without the checkpoint the exported
  /// copy silently loses everything since the last automatic one.
  Future<Uint8List> exportBytes() async {
    final db = await _database;
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    return File(db.path).readAsBytes();
  }

  /// True when [path] looks like a Narrately backup rather than some other
  /// file the user picked.
  Future<bool> looksLikeBackup(String path) async {
    Database? probe;
    try {
      probe = await openDatabase(path, readOnly: true);
      final tables = await probe.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final names = tables.map((row) => row['name'] as String).toSet();
      return names.contains('books') && names.contains('user_stats');
    } catch (e) {
      return false;
    } finally {
      await probe?.close();
    }
  }

  static const List<String> _databaseFiles = ['', '-wal', '-shm'];

  /// Where the current database waits while a backup takes its place.
  static String _previousPath(String livePath) => '$livePath.previous';

  /// Replaces the live database with the backup at [path].
  ///
  /// The backup is copied, checked and upgraded next to the live database
  /// first, and the live one is only set aside once that has worked. A backup
  /// that is damaged, or that a newer version of the app made, therefore
  /// leaves the library as it was.
  Future<void> restoreFrom(String path) async {
    final db = await _database;
    final livePath = db.path;
    final stagedPath = '$livePath.restore';

    await _deleteDatabaseFiles(stagedPath);
    try {
      await File(path).copy(stagedPath);
      await _prepareBackup(stagedPath);
    } catch (_) {
      await _deleteDatabaseFiles(stagedPath);
      rethrow;
    }

    // Anything that asks for the database during the swap waits for it to
    // finish, instead of opening an empty one in the gap.
    _db = null;
    final swap = _swapIn(db, stagedPath, livePath);
    _opening = swap;
    try {
      await swap;
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }

  /// Makes sure the copied backup is sound and brings it up to this version.
  Future<void> _prepareBackup(String path) async {
    final probe = await openDatabase(path, singleInstance: false);
    try {
      final version = await probe.getVersion();
      if (version > _schemaVersion) {
        throw const BookParseException(
          'This backup was made by a newer version of Narrately. Update the '
          'app, then restore it again.',
        );
      }
      final check = await probe.rawQuery('PRAGMA quick_check(1)');
      if (check.isEmpty || check.first.values.first != 'ok') {
        throw const BookParseException(
          'This backup is damaged and was not restored.',
        );
      }
    } finally {
      await probe.close();
    }

    final upgraded = await _openAt(path);
    try {
      await upgraded.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } finally {
      await upgraded.close();
    }
  }

  Future<Database> _swapIn(
    Database current,
    String stagedPath,
    String livePath,
  ) async {
    final previousPath = _previousPath(livePath);
    await _deleteDatabaseFiles(previousPath);
    await current.close();

    final Database db;
    try {
      await _moveDatabaseFiles(livePath, previousPath);
      await _moveDatabaseFiles(stagedPath, livePath);
      db = await _openAt(livePath);
    } catch (_) {
      if (await File(previousPath).exists()) {
        await _deleteDatabaseFiles(livePath);
        await _moveDatabaseFiles(previousPath, livePath);
      }
      rethrow;
    }

    // The backup is in place now, and nothing may undo that any more.
    _db = db;
    try {
      await _deleteDatabaseFiles(previousPath);
    } on FileSystemException {
      // Cleared away at the next launch instead.
    }
    return db;
  }

  /// Puts the old database back if the app was killed half way through a
  /// restore, after it was set aside and before the backup took its place.
  Future<void> _recoverInterruptedRestore(String livePath) async {
    final previousPath = _previousPath(livePath);
    if (!await File(previousPath).exists()) return;
    if (await File(livePath).exists()) {
      await _deleteDatabaseFiles(previousPath);
    } else {
      await _moveDatabaseFiles(previousPath, livePath);
    }
  }

  /// The side files go along with the database: a `-wal` that belongs to one
  /// database corrupts another one it ends up next to.
  Future<void> _moveDatabaseFiles(String from, String to) async {
    // The main file moves last, so its presence means the move completed.
    for (final suffix in _databaseFiles.reversed) {
      final file = File('$from$suffix');
      if (await file.exists()) await file.rename('$to$suffix');
    }
  }

  Future<void> _deleteDatabaseFiles(String path) async {
    for (final suffix in _databaseFiles) {
      final file = File('$path$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    _opening = null;
    if (db != null) await db.close();
  }
}
