import 'dart:io';
import 'package:uuid/uuid.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:path/path.dart' as p;
import '../models/book.dart';
import '../models/chapter.dart';
import 'book_parse_exception.dart';
import 'epub_parser_service.dart';
import 'text_decoder.dart';

class PdfParserService {
  final _uuid = const Uuid();

  Future<Book> parsePdf(String filePath) async {
    PdfDocument? opened;
    try {
      final bytes = await File(filePath).readAsBytes();
      final document = opened = PdfDocument(inputBytes: bytes);

      final title = p.basenameWithoutExtension(filePath);
      final author = 'Unknown Author'; // Hard to reliably extract author from PDF metadata without parsing XMP
      
      final chapters = <Chapter>[];
      final bookId = _uuid.v4();
      
      // Attempt to extract from bookmarks
      final bookmarksInfo = _extractBookmarks(document);
      
      if (bookmarksInfo.isNotEmpty) {
        // Sort by page index. Bookmarks on the same page stay in the order
        // the document lists them, which List.sort does not promise.
        final order = {
          for (final (i, bm) in bookmarksInfo.indexed) bm: i,
        };
        bookmarksInfo.sort((a, b) {
          final byPage = a.pageIndex.compareTo(b.pageIndex);
          return byPage != 0 ? byPage : order[a]!.compareTo(order[b]!);
        });

        // Remove duplicates on the same page by keeping the first one
        final uniqueBookmarks = <_PdfBookmarkInfo>[];
        for (final bm in bookmarksInfo) {
          if (uniqueBookmarks.isEmpty || uniqueBookmarks.last.pageIndex != bm.pageIndex) {
            uniqueBookmarks.add(bm);
          } else {
            uniqueBookmarks.last.title += ' / ${bm.title}';
          }
        }
        
        // A document can start its bookmarks well into the text. Whatever
        // comes before the first one was dropped without a word; now only a
        // short stretch is, which is a title page or a table of contents.
        final firstPage = uniqueBookmarks.first.pageIndex;
        if (firstPage > 0) {
          final text = _cleanText(
            _extractText(document, 0, firstPage - 1),
          );
          final wordCount = EpubParserService.countWords(text);
          if (wordCount >= _minLeadingWords) {
            chapters.add(Chapter(
              id: _uuid.v4(),
              bookId: bookId,
              index: 0,
              title: firstPage == 1 ? 'Page 1' : 'Pages 1 - $firstPage',
              textContent: text,
              wordCount: wordCount,
            ));
          }
        }

        for (int i = 0; i < uniqueBookmarks.length; i++) {
          final bm = uniqueBookmarks[i];
          final startPage = bm.pageIndex;
          
          // The end page is the page before the next bookmark, or the last page
          final endPage = (i < uniqueBookmarks.length - 1) 
              ? uniqueBookmarks[i + 1].pageIndex - 1 
              : document.pages.count - 1;
              
          if (startPage <= endPage) {
            final text = _extractText(document, startPage, endPage);
            final cleanedText = _cleanText(text);
            final wordCount = EpubParserService.countWords(cleanedText);
            
            if (wordCount > 0) {
              chapters.add(Chapter(
                id: _uuid.v4(),
                bookId: bookId,
                index: chapters.length,
                title: bm.title,
                textContent: cleanedText,
                wordCount: wordCount,
              ));
            }
          }
        }

        // The same publisher boilerplate an EPUB carries: cover, copyright
        // page, table of contents. Kept only if dropping it empties the book.
        final content = chapters.where((c) {
          return !EpubParserService.isFrontMatter(
            c.title,
            c.textContent,
            c.wordCount,
          );
        }).toList();
        if (content.isNotEmpty && content.length != chapters.length) {
          chapters
            ..clear()
            ..addAll([
              for (var i = 0; i < content.length; i++)
                content[i].copyWith(index: i),
            ]);
        }
      }
      
      // Fallback: chunk by every 10 pages if no bookmarks or if bookmarks extraction failed to yield text
      if (chapters.isEmpty) {
        final pagesPerChapter = 10;
        final totalPages = document.pages.count;
        
        for (int i = 0; i < totalPages; i += pagesPerChapter) {
          final startPage = i;
          final endPage = (i + pagesPerChapter - 1).clamp(0, totalPages - 1);
          
          final text = _extractText(document, startPage, endPage);
          final cleanedText = _cleanText(text);
          final wordCount = EpubParserService.countWords(cleanedText);
          
          if (wordCount > 0) {
            chapters.add(Chapter(
              id: _uuid.v4(),
              bookId: bookId,
              index: chapters.length,
              title: 'Pages ${startPage + 1} - ${endPage + 1}',
              textContent: cleanedText,
              wordCount: wordCount,
            ));
          }
        }
      }
      
      if (chapters.isEmpty) {
        throw const BookParseException(
          'This PDF has no text to read aloud. It is probably a scan, which '
          'is only pictures of the pages.',
        );
      }

      return Book(
        id: bookId,
        title: title,
        author: author,
        filePath: filePath,
        coverImagePath: null, // PDF cover extraction is complex, skip for now
        chapters: chapters,
      );
    } on BookParseException {
      rethrow;
    } catch (e) {
      throw BookParseException(
        'This PDF could not be read: ${describeError(e)}',
      );
    } finally {
      opened?.dispose();
    }
  }

  /// Words before the first bookmark that are worth keeping as a chapter.
  static const int _minLeadingWords = 300;
  
  List<_PdfBookmarkInfo> _extractBookmarks(PdfDocument document) {
    final result = <_PdfBookmarkInfo>[];
    try {
      for (int i = 0; i < document.bookmarks.count; i++) {
        final bm = document.bookmarks[i];
        _processBookmark(bm, document, result);
      }
    } catch (e) {
      // Ignore bookmark extraction errors
    }
    return result;
  }

  void _processBookmark(PdfBookmark bookmark, PdfDocument document, List<_PdfBookmarkInfo> result) {
    try {
      if (bookmark.destination != null) {
        final page = bookmark.destination!.page;
        final pageIndex = document.pages.indexOf(page);
        if (pageIndex >= 0) {
          result.add(_PdfBookmarkInfo(title: bookmark.title, pageIndex: pageIndex));
        }
      }
    } catch (e) {
      // A bookmark that leads nowhere can still have children that do not.
    }

    try {
      for (int i = 0; i < bookmark.count; i++) {
        _processBookmark(bookmark[i], document, result);
      }
    } catch (e) {
      // Ignore errors for individual bookmarks
    }
  }

  /// The text of the pages from [first] to [last].
  ///
  /// Many PDFs, everything typeset with LaTeX among them, hold no spaces:
  /// the words are only placed apart. `extractText` runs those together into
  /// one endless word, while the line extractor goes by the distances.
  static String _extractText(PdfDocument document, int first, int last) {
    final extractor = PdfTextExtractor(document);
    final text =
        extractor.extractText(startPageIndex: first, endPageIndex: last);
    final words = EpubParserService.countWords(text);
    if (text.length < 40 || text.length < words * _longWords) return text;

    final spaced = _joinLines(
      extractor.extractTextLines(startPageIndex: first, endPageIndex: last),
    );
    // Languages written without spaces look the same, and are left alone.
    return EpubParserService.countWords(spaced) >= words * 2 ? spaced : text;
  }

  /// Characters per word, spaces included, that no language averages.
  static const int _longWords = 15;

  /// Puts lines back together as text, with a blank line where the distance
  /// between two of them shows a new paragraph.
  static String _joinLines(List<TextLine> lines) {
    final text = StringBuffer();
    TextLine? previous;
    for (final line in lines) {
      if (line.text.trim().isEmpty) continue;
      if (previous != null) {
        final before = previous.bounds;
        final now = line.bounds;
        if (line.pageIndex != previous.pageIndex) {
          // A sentence can go on over the page.
          final ended = RegExp(r'[.!?…:”"»]\s*$').hasMatch(previous.text);
          text.write(ended ? '\n\n' : '\n');
        } else if (now.top < before.bottom &&
            now.bottom > before.top &&
            now.left >= before.right - 1) {
          // Still the same line, after a change of font or a raised number.
          if (now.left - before.right > 1) text.write(' ');
        } else if (now.top - before.bottom > before.height * 0.4 ||
            now.top < before.top) {
          text.write('\n\n');
        } else {
          text.write('\n');
        }
      }
      text.write(line.text.trim());
      previous = line;
    }
    return text.toString();
  }

  String _cleanText(String text) {
    // Basic cleanup for PDF extracted text
    var cleaned = stripControlCharacters(text.replaceAll('\r\n', '\n'));
    // Remove multiple consecutive newlines
    cleaned = cleaned.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return cleaned.trim();
  }
}

class _PdfBookmarkInfo {
  String title;
  final int pageIndex;
  
  _PdfBookmarkInfo({required this.title, required this.pageIndex});
}
