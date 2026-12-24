import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:epub_pro/epub_pro.dart';
import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

import '../models/book.dart';
import '../models/chapter.dart';
import 'book_parse_exception.dart';

class EpubParserService {
  final _uuid = const Uuid();

  /// The title the table of contents gives each file. epub_pro leaves out
  /// everything under a heading that is not itself a link, such as "Part
  /// One", and names those chapters after the first words in them.
  static Map<String, String> _listedTitles(EpubBook book) {
    final titles = <String, String>{};
    void collect(List<EpubNavigationPoint> points) {
      for (final point in points) {
        final source = point.content?.source;
        final title = point.navigationLabels.firstOrNull?.text?.trim() ?? '';
        if (source != null && title.isNotEmpty) {
          var file = source.split('#').first;
          try {
            file = Uri.decodeFull(file);
          } catch (_) {
            // Not encoded after all.
          }
          titles.putIfAbsent(file, () => title);
        }
        collect(point.childNavigationPoints);
      }
    }

    collect(book.schema?.navigation?.navMap?.points ?? const []);
    return titles;
  }

  Future<Book> parseEpub(String filePath, String appDocsDir) async {
    try {
      final epubBook = await _readBook(await File(filePath).readAsBytes());

      final title = epubBook.title?.trim().isNotEmpty == true
          ? epubBook.title!.trim()
          : 'Unknown Title';

      final author = epubBook.author?.trim().isNotEmpty == true
          ? epubBook.author!.trim()
          : 'Unknown Author';

      final language = _firstLanguage(epubBook);

      final flattenedChapters = _flattenChapters(epubBook.chapters);

      final bookId = _uuid.v4();
      final chapters = <Chapter>[];
      final frontMatterIds = <String>{};
      final listedTitles = _listedTitles(epubBook);
      final seenFiles = <String>{};

      for (int i = 0; i < flattenedChapters.length; i++) {
        final epubChap = flattenedChapters[i];
        
        // Prevent duplication if multiple TOC entries point to the same HTML file
        if (epubChap.contentFileName != null) {
          if (seenFiles.contains(epubChap.contentFileName!)) {
            continue;
          }
          seenFiles.add(epubChap.contentFileName!);
        }
        
        final listed = listedTitles[epubChap.contentFileName];
        final chapTitle = listed ??
            (epubChap.title?.trim().isNotEmpty == true
                ? epubChap.title!
                : 'Chapter ${chapters.length + 1}');

        final plainText = stripLeadingTitle(
          EpubParserService.extractPlainText(epubChap.htmlContent),
          chapTitle,
        );
        final wordCount = EpubParserService.countWords(plainText);

        // Skip completely empty chapters
        if (wordCount == 0) continue;

        final chapterId = _uuid.v4();
        if (isFrontMatter(chapTitle, plainText, wordCount)) {
          frontMatterIds.add(chapterId);
        }

        chapters.add(Chapter(
          id: chapterId,
          bookId: bookId,
          index: chapters.length,
          title: chapTitle,
          textContent: plainText,
          wordCount: wordCount,
        ));
      }

      if (chapters.isEmpty) {
        throw const BookParseException(
          'This EPUB has no text to read aloud. It may be made of images, or '
          'be copy-protected.',
        );
      }

      // Written only now, so a book that is turned away leaves no file behind.
      String? coverImagePath;
      if (epubBook.coverImage case final cover?) {
        final coverFile = File('$appDocsDir/${_uuid.v4()}_cover.png');
        await coverFile.writeAsBytes(img.encodePng(cover));
        coverImagePath = coverFile.path;
      }

      // Publisher boilerplate is dropped, unless that would empty the book.
      var content =
          chapters.where((c) => !frontMatterIds.contains(c.id)).toList();
      if (content.isEmpty) content = chapters;

      // If we still have too many tiny chapters, concatenate them
      final mergedChapters = _mergeTinyChapters(content);

      return Book(
        id: bookId,
        title: title,
        author: author,
        filePath: filePath,
        coverImagePath: coverImagePath,
        language: language,
        chapters: mergedChapters,
      );
    } on BookParseException {
      rethrow;
    } catch (e) {
      throw BookParseException(
        'This EPUB could not be read: ${describeError(e)}',
      );
    }
  }

  static String? _firstLanguage(EpubBook book) {
    final languages = book.schema?.package?.metadata?.languages;
    if (languages == null) return null;
    for (final language in languages) {
      final trimmed = language.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  /// Section titles that mark publisher front matter rather than something a
  /// listener wants read. Compared against the trimmed, lower-cased title.
  static const Set<String> _frontMatterTitles = {
    'cover', 'cover page', 'title page', 'titlepage', 'half title',
    'half-title', 'halftitle', 'copyright', 'copyright page', 'copyright notice',
    'colophon', 'imprint', 'front matter', 'frontmatter', 'also by this author',
    'about the publisher', 'praise for this book', 'table of contents',
    'contents',
    // Romanian. Each is listed with and without diacritics, because the
    // table of contents is typed by hand and often has none.
    'copertă', 'coperta', 'pagina de titlu', 'pagină de titlu',
    'pagina de gardă', 'pagina de garda', 'drepturi de autor', 'cuprins',
    'tabla de materii', 'tablă de materii', 'casetă tehnică',
    'caseta tehnica', 'caseta tehnică', 'colofon', 'despre editură',
    'despre editura', 'de același autor', 'de acelasi autor',
  };

  static final RegExp _copyrightMarker = RegExp(
    r'all rights reserved|may not be reproduced|©|\bisbn\b|'
    r'toate drepturile (?:sunt )?rezervate|descrierea cip|'
    r'drepturile asupra acestei',
    caseSensitive: false,
  );

  /// True for a section the listener did not ask to hear, such as the cover or
  /// the licence page. The word-count bound keeps a real chapter that happens
  /// to mention a copyright from being thrown away.
  static bool isFrontMatter(String title, String text, int wordCount) {
    if (_frontMatterTitles.contains(title.trim().toLowerCase())) return true;
    return wordCount < 300 && _copyrightMarker.hasMatch(text);
  }

  /// Drops a heading that only repeats the chapter's own title, which is what
  /// an `<h1>` matching the table-of-contents label produces.
  static String stripLeadingTitle(String text, String title) {
    final heading = title.trim();
    if (heading.isEmpty) return text;

    final body = text.trimLeft();
    if (body.length <= heading.length) return text;
    if (body.substring(0, heading.length).toLowerCase() !=
        heading.toLowerCase()) {
      return text;
    }

    // Only strip it when the title stands alone on its own line, so a chapter
    // whose first sentence begins with its title is left intact. Trailing
    // spaces before the break are common in extracted markup.
    final rest =
        body.substring(heading.length).replaceFirst(RegExp(r'^[ \t]+'), '');
    if (!rest.startsWith('\n')) return text;

    return rest.trimLeft();
  }

  List<Chapter> _mergeTinyChapters(List<Chapter> original) {
    if (original.isEmpty) return original;
    
    final merged = <Chapter>[];
    Chapter current = original.first;
    
    for (int i = 1; i < original.length; i++) {
      final next = original[i];
      // If current is less than 500 words or the next is less than 500 words, merge them
      // (This prevents tiny 1-minute chapters)
      if (current.wordCount < 500 || next.wordCount < 100) {
        // The first title names the merged section. Joining every title with
        // " / " produced entries like "Mr. Max Muller's Reply / Part II: The
        // Story of Daphne / Mr. Max Muller's Method in Controversy". The
        // absorbed titles stay in the body as section headings.
        current = current.copyWith(
          textContent: '${current.textContent}\n\n${next.title}\n\n${next.textContent}',
          wordCount: current.wordCount + next.wordCount,
        );
      } else {
        merged.add(current.copyWith(index: merged.length));
        current = next;
      }
    }
    merged.add(current.copyWith(index: merged.length));
    
    return merged;
  }

  List<EpubChapter> _flattenChapters(List<EpubChapter> chapters) {
    final result = <EpubChapter>[];
    for (final chapter in chapters) {
      result.add(chapter);
      if (chapter.subChapters.isNotEmpty) {
        result.addAll(_flattenChapters(chapter.subChapters));
      }
    }
    return result;
  }

  static final RegExp _headBlock =
      RegExp(r'<head\b[^>]*>.*?</head>', caseSensitive: false, dotAll: true);
  static final RegExp _scriptOrStyle = RegExp(
    r'<(script|style)\b[^>]*>.*?</\1\s*>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _blockTag = RegExp(
    r'</?(?:p|div|h[1-6]|li|ul|ol|dl|dt|dd|blockquote|section|article|header|'
    r'footer|aside|figure|figcaption|table|caption|tr|pre|hr|center|address)'
    r'\b[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _cellTag =
      RegExp(r'</?(?:td|th)\b[^>]*>', caseSensitive: false);
  static final RegExp _comment = RegExp(r'<!--.*?-->', dotAll: true);

  static String extractPlainText(String? html) {
    if (html == null || html.isEmpty) return '';

    // Everything in <head> is metadata, not narration. Leaving it in meant the
    // <title> element was read aloud immediately before the <h1> that repeats
    // it, and a <style> block would have been dictated as CSS.
    var text = html.replaceAll(_headBlock, ' ');
    text = text.replaceAll(_scriptOrStyle, ' ');
    text = text.replaceAll(_comment, ' ');

    text = text.replaceAll(_blockTag, '\n\n');
    // Cells of one row stay together, but not run into one word.
    text = text.replaceAll(_cellTag, ' ');
    text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    
    text = decodeEntities(text);

    text = text.replaceAll(RegExp(r'[ \t]+'), ' ');
    text = text.replaceAll(RegExp(r' \n'), '\n');
    text = text.replaceAll(RegExp(r'\n '), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  /// Reads the book, working around what epub_pro cannot do.
  ///
  /// It gives up on the whole book over any fault in its table of contents or
  /// its list of files, so each attempt relies on less of them than the one
  /// before. The last goes by nothing but the reading order.
  static Future<EpubBook> _readBook(Uint8List bytes) async {
    try {
      return await EpubReader.readBook(
        _rewritePackage(bytes, (opf, _) => _markNav(opf) ?? opf) ?? bytes,
      );
    } catch (_) {
      final attempts = <String? Function(String opf, Set<String> files)>[
        (opf, _) => _asEpub2(opf),
        (opf, _) => _markLikelyNav(opf),
        _readingOrderOnly,
      ];
      for (final attempt in attempts) {
        final changed = _rewritePackage(bytes, attempt);
        if (changed == null) continue;
        try {
          return await EpubReader.readBook(changed);
        } catch (_) {
          // The first error is the one about the book as it is.
        }
      }
      rethrow;
    }
  }

  /// [bytes] with [change] applied to the package document. [change] is given
  /// the document and the files there are, named the way the document names
  /// them. Null when it returns null, or the archive cannot be rewritten.
  static Uint8List? _rewritePackage(
    Uint8List bytes,
    String? Function(String opf, Set<String> files) change,
  ) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final index = archive.files.indexWhere((f) => f.name.endsWith('.opf'));
      if (index == -1) return null;

      final file = archive.files[index];
      final folder = file.name.substring(0, file.name.lastIndexOf('/') + 1);

      final opfBefore = _byteString(file);
      _usePlainNames(archive, folder);

      final opf = _byteString(archive.files[index]);
      final changed = change(opf, {
        for (final f in archive.files)
          if (f.name.startsWith(folder) && f.size > 0)
            f.name.substring(folder.length),
      });
      if (changed == null) return null;
      if (changed == opfBefore) return bytes;

      archive[index] = _fileOf(file.name, changed);
      if (changed.contains(_blankContentsName)) {
        archive.add(_fileOf('$folder$_blankContentsName', _blankContents));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    } catch (e) {
      // epub_pro then reports what is wrong with the file itself.
      return null;
    }
  }

  /// The content of [file] with one character per byte, so whatever its
  /// encoding is, the parts left alone go back exactly as they were.
  static String _byteString(ArchiveFile file) =>
      String.fromCharCodes(file.content as List<int>);

  static ArchiveFile _fileOf(String name, String byteString) =>
      ArchiveFile(name, byteString.length, byteString.codeUnits);

  /// [text] as the package document holds it, one character per byte.
  static String _asBytes(String text) => String.fromCharCodes(utf8.encode(text));

  static final RegExp _plainName = RegExp(r'^[A-Za-z0-9_./-]+$');
  static final RegExp _link = RegExp(
    r"""(\s(?:href|src)\s*=\s*)(["'])([^"'#]+)((?:#[^"']*)?)\2""",
    caseSensitive: false,
  );

  /// Renames the files in [folder] whose names have spaces, diacritics and
  /// the like, wherever the list of files and the table of contents refer to
  /// them. epub_pro decodes such names in one place and not in another, so it
  /// does not find "chapter%201.xhtml", and stops at any diacritic.
  static void _usePlainNames(Archive archive, String folder) {
    final renamed = <String, String>{};
    for (var i = 0; i < archive.length; i++) {
      final file = archive[i];
      if (!file.isFile || !file.name.startsWith(folder)) continue;
      final name = file.name.substring(folder.length);
      if (_plainName.hasMatch(name)) continue;

      final dot = name.lastIndexOf('.');
      final extension = dot == -1 ? '' : name.substring(dot);
      final plain = 'narrately-$i'
          '${_plainName.hasMatch(extension) ? extension : ''}';
      renamed[_asBytes(name)] = plain;
      archive[i] = ArchiveFile('$folder$plain', file.size, file.content);
    }
    if (renamed.isEmpty) return;

    for (var i = 0; i < archive.length; i++) {
      final file = archive[i];
      final name = file.name.toLowerCase();
      final isPage = name.endsWith('html') || name.endsWith('.htm');
      if (!isPage && !name.endsWith('.opf') && !name.endsWith('.ncx')) continue;

      final text = _byteString(file);
      if (isPage && !text.contains('<nav')) continue;
      final changed = text.replaceAllMapped(_link, (match) {
        final plain = renamed[_linkedName(match.group(3)!)];
        if (plain == null) return match.group(0)!;
        final quote = match.group(2)!;
        return '${match.group(1)}$quote$plain${match.group(4)}$quote';
      });
      if (changed != text) archive[i] = _fileOf(file.name, changed);
    }
  }

  /// The file name a link stands for, one character per byte.
  static String _linkedName(String link) {
    final name = link.replaceAll('&amp;', '&');
    if (!name.contains('%')) return name;
    try {
      return _asBytes(Uri.decodeComponent(name));
    } catch (_) {
      return name;
    }
  }

  static const String _blankContentsName = 'narrately-contents.ncx';

  /// A table of contents with nothing in it. epub_pro adds every page that is
  /// missing from the contents in reading order, titled by its heading.
  static const String _blankContents =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
      '<head/><docTitle><text>Contents</text></docTitle><navMap/></ncx>';

  static final RegExp _spineTag =
      RegExp(r'<((?:\w+:)?)spine\b[^>]*>', caseSensitive: false);

  /// The package document with a blank table of contents, and without the
  /// pictures, fonts and the like that it lists but the book does not have.
  /// A missing page still fails, since text would go missing unnoticed.
  static String? _readingOrderOnly(String opf, Set<String> files) {
    final spine = _spineTag.firstMatch(opf);
    if (spine == null) return null;

    final prefix = spine.group(1)!;
    final selfClosing = spine.group(0)!.endsWith('/>') ? '/' : '';
    var added = false;
    return opf
        .replaceFirst(
          _spineTag,
          '<${prefix}spine toc="narrately-contents"$selfClosing>',
        )
        .replaceFirstMapped(
          _packageVersion3,
          (match) => '${match.group(1)}2.0',
        )
        .replaceAllMapped(_manifestItem, (match) {
      final tag = match.group(0)!;
      final present = files.contains(_attribute(tag, 'href')) ||
          _attribute(tag, 'media-type').contains('html');
      final blank = added
          ? ''
          : '<${prefix}item id="narrately-contents" '
              'href="$_blankContentsName" '
              'media-type="application/x-dtbncx+xml"/>';
      added = true;
      return present ? '$blank$tag' : blank;
    });
  }

  static final RegExp _packageVersion3 = RegExp(
    r"""(<(?:\w+:)?package\b[^>]*?\bversion\s*=\s*["'])3(?:\.\d+)?(?=["'])""",
    caseSensitive: false,
  );
  static final RegExp _manifestItem = RegExp(
    r'<(?:\w+:)?item\s[^>]*(?:/>|>\s*</(?:\w+:)?item\s*>)',
    caseSensitive: false,
  );
  static final RegExp _spineToc = RegExp(
    r"""<(?:\w+:)?spine\b[^>]*?\btoc\s*=\s*["'][^"']+["']""",
    caseSensitive: false,
  );
  static final RegExp _properties = RegExp(
    r"""\s+properties\s*=\s*(?:"([^"]*)"|'([^']*)')""",
    caseSensitive: false,
  );

  /// The value of [name] in an XML start tag.
  static String _attribute(String tag, String name) {
    final match = RegExp(
      '\\s$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
      caseSensitive: false,
    ).firstMatch(tag);
    return match?.group(1) ?? match?.group(2) ?? '';
  }

  /// An EPUB 3 package document with its table of contents marked the one way
  /// epub_pro recognises: "nav scripted" is allowed, and just as much the
  /// contents. Null when it needs no change, or declares no contents.
  static String? _markNav(String opf) {
    for (final match in _manifestItem.allMatches(opf)) {
      final tag = match.group(0)!;
      final properties = _attribute(tag, 'properties');
      if (properties == 'nav') return null;
      if (properties.split(RegExp(r'\s+')).contains('nav')) {
        return _withNav(opf, tag);
      }
    }
    return null;
  }

  /// The package document with the first page named like a table of contents
  /// marked as one.
  static String? _markLikelyNav(String opf) {
    if (!_packageVersion3.hasMatch(opf)) return null;
    for (final match in _manifestItem.allMatches(opf)) {
      final tag = match.group(0)!;
      final name =
          '${_attribute(tag, 'id')} ${_attribute(tag, 'href')}'.toLowerCase();
      if (_attribute(tag, 'media-type').contains('html') &&
          (name.contains('nav') || name.contains('toc'))) {
        return _withNav(opf, tag);
      }
    }
    return null;
  }

  static String _withNav(String opf, String item) {
    final marked = item
        .replaceFirst(_properties, '')
        .replaceFirst(RegExp(r'\s*/?>[^>]*(?:>)?$'), ' properties="nav"/>');
    return opf.replaceFirst(item, marked);
  }

  /// The package document declared as EPUB 2, when it has an EPUB 2 table of
  /// contents to be read by. Null when it is not EPUB 3 or has none.
  static String? _asEpub2(String opf) {
    if (!_packageVersion3.hasMatch(opf) || !_spineToc.hasMatch(opf)) {
      return null;
    }
    return opf.replaceFirstMapped(
      _packageVersion3,
      (match) => '${match.group(1)}2.0',
    );
  }

  static final RegExp _entity = RegExp(
    r'&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([A-Za-z][A-Za-z0-9]*));',
  );

  /// HTML's names for the characters U+00A0 to U+00FF, in order.
  static const String _latin1Names =
      'nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo '
      'not shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil '
      'sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc '
      'Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave '
      'Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times '
      'Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute '
      'acirc atilde auml aring aelig ccedil egrave eacute ecirc euml '
      'igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml '
      'divide oslash ugrave uacute ucirc uuml yacute thorn yuml';

  static final Map<String, String> _namedEntities = {
    for (final (i, name) in _latin1Names.split(' ').indexed)
      name: String.fromCharCode(0xa0 + i),
    // An ordinary space reads the same, and a soft hyphen is not there at all.
    'nbsp': ' ', 'ensp': ' ', 'emsp': ' ', 'thinsp': ' ',
    'shy': '', 'zwj': '', 'zwnj': '', 'lrm': '', 'rlm': '',
    'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'",
    'mdash': '—', 'ndash': '–', 'minus': '−', 'hellip': '…',
    'lsquo': '‘', 'rsquo': '’', 'sbquo': '‚',
    'ldquo': '“', 'rdquo': '”', 'bdquo': '„', 'ldquor': '„',
    'lsaquo': '‹', 'rsaquo': '›',
    'bull': '•', 'dagger': '†', 'Dagger': '‡', 'permil': '‰',
    'prime': '′', 'Prime': '″', 'euro': '€', 'trade': '™',
    // Romanian. The cedilla forms are what the names stand for; the letters
    // are normalised with the rest of the text once the language is known.
    'Abreve': 'Ă', 'abreve': 'ă', 'Scedil': 'Ş', 'scedil': 'ş',
    'Tcedil': 'Ţ', 'tcedil': 'ţ',
    // Central European names, which turn up in any translated book.
    'OElig': 'Œ', 'oelig': 'œ', 'Scaron': 'Š', 'scaron': 'š',
    'Zcaron': 'Ž', 'zcaron': 'ž', 'Ccaron': 'Č', 'ccaron': 'č',
    'Cacute': 'Ć', 'cacute': 'ć', 'Yuml': 'Ÿ',
    'Lstrok': 'Ł', 'lstrok': 'ł', 'Odblac': 'Ő', 'odblac': 'ő',
    'Udblac': 'Ű', 'udblac': 'ű',
  };

  /// Turns character references into the characters they stand for.
  ///
  /// This matters well beyond the handful of typographic ones: a book whose
  /// text is escaped writes Romanian diacritics as `&#537;` or `&icirc;`, and
  /// left undecoded the engine reads the digits or the letters aloud.
  ///
  /// Everything is replaced in one pass, so an escaped reference such as
  /// `&amp;#537;` survives as literal text instead of being decoded twice.
  static String decodeEntities(String input) {
    return input.replaceAllMapped(_entity, (match) {
      final original = match.group(0)!;
      if (match.group(3) case final name?) {
        return _namedEntities[name] ?? original;
      }
      final decimal = match.group(1);
      return _fromCharCode(
        decimal != null
            ? int.tryParse(decimal)
            : int.tryParse(match.group(2)!, radix: 16),
        original,
      );
    });
  }

  static String _fromCharCode(int? code, String original) {
    if (code == null || code > 0x10ffff) return original;
    // Surrogate halves are not characters on their own.
    if (code >= 0xd800 && code <= 0xdfff) return original;
    // Tab, newline and carriage return carry layout; other controls do not.
    if (code < 0x20 && code != 0x09 && code != 0x0a && code != 0x0d) {
      return original;
    }
    return String.fromCharCode(code);
  }

  static int countWords(String text) {
    if (text.trim().isEmpty) return 0;
    return text.trim().split(RegExp(r'\s+')).length;
  }
}
