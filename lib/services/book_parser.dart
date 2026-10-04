import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/book.dart';
import 'book_fingerprint.dart';
import 'book_parse_exception.dart';
import 'epub_parser_service.dart';
import 'language_detector.dart';
import 'pdf_parser_service.dart';
import 'romanian_text.dart';
import 'text_book_parser.dart';
import 'voice_matcher.dart';

/// Every extension the app can import, without the dot.
const List<String> bookFileExtensions = [
  'epub',
  'pdf',
  ...TextBookParser.extensions,
];

bool isBookFile(String path) {
  final extension = p.extension(path).toLowerCase();
  if (extension.isEmpty) return false;
  return bookFileExtensions.contains(extension.substring(1));
}

/// Arguments for [parseBookFile]. A single sendable object, because that is
/// what `compute` accepts.
class ParseRequest {
  final String filePath;
  final String appDocsDir;

  const ParseRequest({required this.filePath, required this.appDocsDir});
}

/// Reads and parses a book file. Meant to be run through `compute`.
///
/// Reading the bytes and running epub_pro or syncfusion are all synchronous
/// enough to hold the UI thread for seconds, which is why the import progress
/// bar could not even animate while it was happening.
///
/// Plugin channels are unavailable on a background isolate, so the documents
/// directory is resolved by the caller and passed in rather than looked up
/// here with path_provider.
Future<Book> parseBookFile(ParseRequest request) async {
  final Book book;
  if (request.filePath.toLowerCase().endsWith('.pdf')) {
    book = await PdfParserService().parsePdf(request.filePath);
  } else if (TextBookParser.handles(request.filePath)) {
    book = await TextBookParser().parse(request.filePath);
  } else {
    book = await EpubParserService()
        .parseEpub(request.filePath, request.appDocsDir);
  }
  return withResolvedLanguage(book);
}

/// Settles which language [book] is narrated in, and repairs Romanian text
/// while the language is known.
///
/// Done once for every format: a PDF or text file has no language at all, and
/// an EPUB's own claim is checked against what the text actually reads like.
Book withResolvedLanguage(Book book) {
  final language = resolveBookLanguage(
    book.language,
    [for (final chapter in book.chapters) chapter.textContent],
  );
  if (language == null) return book;

  if (primaryLanguageCode(language) != 'ro') {
    return book.copyWith(language: language);
  }

  return book.copyWith(
    language: language,
    title: normalizeRomanianDiacritics(book.title),
    author: normalizeRomanianDiacritics(book.author),
    chapters: [
      for (final chapter in book.chapters)
        chapter.copyWith(
          title: normalizeRomanianDiacritics(chapter.title),
          textContent: normalizeRomanianDiacritics(chapter.textContent),
        ),
    ],
  );
}

/// Fingerprints each path that can still be read, keyed by path.
///
/// Paths that no longer exist, or cannot be read, are simply absent from the
/// result: a book whose cached source file is gone cannot be matched, and that
/// is not an error.
Future<Map<String, String>> fingerprintFiles(List<String> paths) async {
  final results = <String, String>{};

  for (final path in paths) {
    if (results.containsKey(path)) continue;
    try {
      final file = File(path);
      if (!await file.exists()) continue;
      results[path] = bookFingerprint(await file.readAsBytes());
    } catch (e) {
      // Unreadable file: leave it out.
      continue;
    }
  }

  return results;
}

/// Every book file under [directory], subfolders included, in path order.
/// Meant to be run through `compute`.
///
/// A subfolder that cannot be opened is skipped rather than failing the whole
/// walk: one protected directory should not hide the books next to it.
Future<List<String>> findBookFiles(String directory) async {
  final found = <String>[];

  final entities = Directory(directory)
      .list(recursive: true, followLinks: false)
      .handleError((Object _) {});

  await for (final entity in entities) {
    if (entity is File && isBookFile(entity.path)) found.add(entity.path);
  }

  found.sort();
  return found;
}

/// Arguments for [saveCoverImage].
class CoverRequest {
  final String sourcePath;
  final String appDocsDir;

  const CoverRequest({required this.sourcePath, required this.appDocsDir});
}

/// Covers are shown at most a few hundred pixels wide; a phone photo is ten
/// times that and would be decoded in full for every library card.
const int _coverWidth = 600;

/// Copies a picked image into the app's storage as a book cover and returns
/// where it was written. Meant to be run through `compute`.
Future<String> saveCoverImage(CoverRequest request) async {
  final Uint8List bytes = await File(request.sourcePath).readAsBytes();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const BookParseException(
      'That file is not an image this app can read.',
    );
  }

  final sized = decoded.width > _coverWidth
      ? img.copyResize(decoded, width: _coverWidth)
      : decoded;

  final file = File(
    p.join(request.appDocsDir, '${const Uuid().v4()}_cover.png'),
  );
  await file.writeAsBytes(img.encodePng(sized));
  return file.path;
}
