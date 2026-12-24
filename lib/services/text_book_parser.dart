import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/book.dart';
import '../models/chapter.dart';
import 'book_parse_exception.dart';
import 'epub_parser_service.dart';
import 'language_detector.dart';
import 'speech_text.dart';
import 'text_decoder.dart';

/// One chapter of a text file, before it becomes a [Chapter].
class TextSection {
  final String title;
  final String text;

  const TextSection(this.title, this.text);
}

class ParsedTextBook {
  final String title;
  final String author;

  /// What the file says about itself, if anything. The import path checks it
  /// against the text before trusting it.
  final String? language;

  final List<TextSection> sections;

  const ParsedTextBook({
    required this.title,
    required this.author,
    required this.language,
    required this.sections,
  });
}

/// Imports plain text, Markdown and single-file HTML.
///
/// None of these formats has a table of contents, so chapters are found by
/// their headings: `#` in Markdown, `<h1>`/`<h2>` in HTML, and in plain text a
/// line such as "Chapter 4" or "Capitolul IV" standing on its own. A file
/// with no headings at all is cut into parts of a comfortable length.
class TextBookParser {
  final _uuid = const Uuid();

  static const Set<String> _htmlExtensions = {'.html', '.htm', '.xhtml'};
  static const Set<String> _markdownExtensions = {'.md', '.markdown'};

  static const List<String> extensions = [
    'txt', 'md', 'markdown', 'html', 'htm', 'xhtml',
  ];

  static bool handles(String filePath) {
    final extension = p.extension(filePath).toLowerCase();
    return extension == '.txt' ||
        _htmlExtensions.contains(extension) ||
        _markdownExtensions.contains(extension);
  }

  Future<Book> parse(String filePath) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final parsed = parseTextBook(
        decodeText(bytes),
        fileName: p.basename(filePath),
      );

      if (parsed.sections.isEmpty) {
        throw const BookParseException('This file has no readable text in it.');
      }

      final bookId = _uuid.v4();
      final chapters = <Chapter>[
        for (var i = 0; i < parsed.sections.length; i++)
          Chapter(
            id: _uuid.v4(),
            bookId: bookId,
            index: i,
            title: parsed.sections[i].title,
            textContent: parsed.sections[i].text,
            wordCount: EpubParserService.countWords(parsed.sections[i].text),
          ),
      ];

      return Book(
        id: bookId,
        title: parsed.title,
        author: parsed.author,
        filePath: filePath,
        language: parsed.language,
        chapters: chapters,
      );
    } on BookParseException {
      rethrow;
    } catch (e) {
      throw BookParseException(
        'This text file could not be read: ${describeError(e)}',
      );
    }
  }
}

/// Marks a heading line. The digit after it is the heading level. A control
/// character is used because it cannot occur in the text of a book:
/// [parseTextBook] strips any that are in the file.
const String _marker = '\u0001';

/// Words in a part when a file has no headings to split on: roughly a quarter
/// of an hour of listening.
const int _wordsPerPart = 2500;

ParsedTextBook parseTextBook(String raw, {required String fileName}) {
  final extension = p.extension(fileName).toLowerCase();
  var text = stripControlCharacters(
    raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
  );

  String? title;
  String? author;
  String? declaredLanguage;

  if (TextBookParser._htmlExtensions.contains(extension)) {
    title = _htmlTitle(text);
    text = _markHtmlHeadings(text);
  } else {
    final header = _GutenbergHeader.strip(text);
    text = header.body;
    title = header.title;
    author = header.author;
    declaredLanguage = header.language;

    text = TextBookParser._markdownExtensions.contains(extension)
        ? _markMarkdown(text)
        : _markPlainHeadings(text);
  }

  final split = _splitMarked(text);
  title ??= split.documentTitle;
  title ??= _titleFromFileName(fileName);

  var sections = [
    for (final section in split.sections)
      TextSection(section.title, unwrapParagraphs(section.text)),
  ].where((s) => EpubParserService.countWords(s.text) > 0).toList();

  final language = detectBookLanguage([for (final s in sections) s.text]);
  final romanian = (declaredLanguage ?? language) == 'ro';

  // A lone section means there were no headings worth the name.
  if (sections.length == 1 &&
      EpubParserService.countWords(sections.first.text) > _wordsPerPart * 1.5) {
    sections = _splitBySize(sections.first.text, romanian ? 'Partea' : 'Part');
  }

  // Text with no heading over it: the whole book when there are no headings
  // at all, otherwise whatever came before the first one.
  final untitled = sections.length == 1
      ? title
      : (romanian ? 'Început' : 'Beginning');
  sections = [
    for (final section in sections)
      TextSection(
        section.title.isEmpty ? untitled : section.title,
        section.text,
      ),
  ];

  // The same boilerplate an EPUB carries, with the same guard against
  // emptying the book.
  final content = sections.where((s) {
    return !EpubParserService.isFrontMatter(
      s.title,
      s.text,
      EpubParserService.countWords(s.text),
    );
  }).toList();
  if (content.isNotEmpty) sections = content;

  return ParsedTextBook(
    title: title,
    author: author ?? 'Unknown Author',
    language: declaredLanguage,
    sections: sections,
  );
}

String _titleFromFileName(String fileName) {
  final name = p.basenameWithoutExtension(fileName).replaceAll('_', ' ').trim();
  return name.isEmpty ? 'Unknown Title' : name;
}

// ------------------------------------------------------------ Project Gutenberg

/// The licence wrapper Project Gutenberg puts around every text, and the
/// catalogue fields at the top of it.
class _GutenbergHeader {
  final String body;
  final String? title;
  final String? author;
  final String? language;

  const _GutenbergHeader(this.body, {this.title, this.author, this.language});

  static final RegExp _start = RegExp(
    r'^\*\*\* ?START OF (?:THE|THIS) PROJECT GUTENBERG EBOOK.*$',
    multiLine: true,
    caseSensitive: false,
  );
  static final RegExp _end = RegExp(
    r'^\*\*\* ?END OF (?:THE|THIS) PROJECT GUTENBERG EBOOK.*$',
    multiLine: true,
    caseSensitive: false,
  );

  static const Map<String, String> _languages = {
    'english': 'en',
    'romanian': 'ro',
  };

  static _GutenbergHeader strip(String text) {
    final start = _start.firstMatch(text);
    if (start == null) return _GutenbergHeader(text);

    final header = text.substring(0, start.start);
    final end = _end.firstMatch(text);
    final bodyEnd = end != null && end.start > start.end ? end.start : text.length;

    final language = _field(header, 'Language')?.toLowerCase();

    return _GutenbergHeader(
      text.substring(start.end, bodyEnd),
      title: _field(header, 'Title'),
      author: _field(header, 'Author'),
      language: language == null ? null : _languages[language],
    );
  }

  static String? _field(String header, String name) {
    final match = RegExp('^$name:[ \\t]*(.+)\$', multiLine: true)
        .firstMatch(header);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }
}

// ------------------------------------------------------------------- headings

/// A plain-text chapter heading. The keyword has to be followed by a number
/// in some form: "Part of the problem was…" also starts with "Part".
final RegExp _headingLine = RegExp(
  r'^(?:'
  r'(?:chapter|capitolul|capitol|part|partea|book|cartea|volume|volumul|act|actul)'
  r'\s+(?:\d{1,3}|[IVXLC]+|one|two|three|four|five|six|seven|eight|nine|ten|'
  r'eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|'
  r'nineteen|twenty|thirty|forty|fifty|first|second|third|unu|doi|trei|patru|'
  r'cinci|șase|sase|șapte|sapte|opt|nouă|noua|zece|întâi|intai|întâia|prima)'
  r'(?:[\s.:—–-].{0,60})?'
  r'|prologue|prolog|epilogue|epilog|introduction|introducere|preface|'
  r'prefață|prefata|foreword|cuvânt[ -]înainte|cuvant[ -]inainte|afterword|'
  r'postfață|postfata|încheiere|incheiere'
  r')[.:]?$',
  caseSensitive: false,
  unicode: true,
);

final RegExp _romanLine = RegExp(r'^[IVXLC]+\.?$');

String _markPlainHeadings(String text) {
  final lines = text.split('\n');

  bool blank(int index) =>
      index < 0 || index >= lines.length || lines[index].trim().isEmpty;

  // A bare numeral is only believed when the file has several, each set off
  // by blank lines: one "I" on its own is more likely a line of verse.
  final romanHeadings = <int>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (!_romanLine.hasMatch(line) || !blank(i - 1) || !blank(i + 1)) continue;
    final value = romanToInt(line.replaceAll('.', ''));
    if (value != null && value <= 100) romanHeadings.add(i);
  }
  final useRoman = romanHeadings.length >= 3;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty || line.length > 80 || !blank(i - 1)) continue;

    if (_headingLine.hasMatch(line) ||
        (useRoman && romanHeadings.contains(i))) {
      lines[i] = '${_marker}1$line';
    }
  }

  return lines.join('\n');
}

final RegExp _markdownHeading = RegExp(r'^ {0,3}(#{1,6})\s+(.*?)\s*#*\s*$');
final RegExp _markdownFence = RegExp(r'^ {0,3}(?:```|~~~)');
final RegExp _markdownRule = RegExp(r'^ {0,3}(?:[-*_]\s*){3,}$');
final RegExp _markdownImage = RegExp(r'!\[[^\]]*\]\([^)]*\)');
final RegExp _markdownLink = RegExp(r'\[([^\]]+)\]\([^)]*\)');
final RegExp _markdownEmphasis = RegExp(r'(\*\*|\*|`|~~)(?=\S)(.+?)(?<=\S)\1');

/// Underscores only mark emphasis around whole words: "snake_case_name" is a
/// name, not a "case" in italics.
final RegExp _markdownUnderscores = RegExp(
  r'(?<![\p{L}\p{N}_])(__|_)(?=\S)(.+?)(?<=\S)\1(?![\p{L}\p{N}_])',
  unicode: true,
);
final RegExp _markdownQuote = RegExp(r'^ {0,3}>\s?');
final RegExp _markdownBullet = RegExp(r'^\s*[-*+]\s+');

/// Reduces Markdown to the words in it, keeping the headings as markers.
String _markMarkdown(String text) {
  final out = <String>[];
  var inFence = false;

  for (final raw in text.split('\n')) {
    if (_markdownFence.hasMatch(raw)) {
      inFence = !inFence;
      continue;
    }
    // Code is not narration.
    if (inFence) continue;

    final heading = _markdownHeading.firstMatch(raw);
    if (heading != null) {
      final level = heading.group(1)!.length;
      final title = _stripInlineMarkdown(heading.group(2)!);
      // Blank lines either side keep a heading out of the paragraph before it.
      out.add('');
      out.add(level <= 2 ? '$_marker$level$title' : title);
      out.add('');
      continue;
    }

    if (_markdownRule.hasMatch(raw)) {
      out.add('');
      continue;
    }

    var line = raw.replaceFirst(_markdownQuote, '');
    line = line.replaceFirst(_markdownBullet, '');
    out.add(_stripInlineMarkdown(line));
  }

  return out.join('\n');
}

String _stripInlineMarkdown(String line) {
  var text = line.replaceAll(_markdownImage, '');
  text = text.replaceAllMapped(_markdownLink, (m) => m.group(1)!);
  // Twice, so that bold wrapped around italic loses both layers.
  for (var pass = 0; pass < 2; pass++) {
    text = text.replaceAllMapped(_markdownEmphasis, (m) => m.group(2)!);
    text = text.replaceAllMapped(_markdownUnderscores, (m) => m.group(2)!);
  }
  return text;
}

final RegExp _htmlTitleTag = RegExp(
  r'<title\b[^>]*>(.*?)</title>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _htmlHeadingTag = RegExp(
  r'<h([12])\b[^>]*>(.*?)</h\1\s*>',
  caseSensitive: false,
  dotAll: true,
);
final RegExp _anyTag = RegExp(r'<[^>]+>');
final RegExp _whitespaceRun = RegExp(r'\s+');

String? _htmlTitle(String html) {
  final match = _htmlTitleTag.firstMatch(html);
  if (match == null) return null;
  final title = EpubParserService.decodeEntities(
    match.group(1)!.replaceAll(_anyTag, ''),
  ).replaceAll(_whitespaceRun, ' ').trim();
  return title.isEmpty ? null : title;
}

String _markHtmlHeadings(String html) {
  final marked = html.replaceAllMapped(_htmlHeadingTag, (match) {
    final title = match
        .group(2)!
        .replaceAll(_anyTag, '')
        .replaceAll(_whitespaceRun, ' ')
        .trim();
    if (title.isEmpty) return ' ';
    return '<p>$_marker${match.group(1)}$title</p>';
  });
  return EpubParserService.extractPlainText(marked);
}

// ------------------------------------------------------------------ splitting

class _RawSection {
  final String title;
  final String text;

  const _RawSection(this.title, this.text);
}

class _Split {
  final String? documentTitle;
  final List<_RawSection> sections;

  const _Split(this.documentTitle, this.sections);
}

_Split _splitMarked(String text) {
  final lines = text.split('\n');

  final headings = <int>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].startsWith(_marker)) headings.add(i);
  }

  int levelOf(int line) => int.parse(lines[line][1]);
  String titleOf(int line) => lines[line].substring(2).trim();

  // One top-level heading above several second-level ones is the name of the
  // book, not its first chapter.
  String? documentTitle;
  final topLevel = headings.where((line) => levelOf(line) == 1).length;
  if (topLevel == 1 &&
      headings.length >= 3 &&
      levelOf(headings.first) == 1) {
    documentTitle = titleOf(headings.first);
    lines[headings.first] = '';
    headings.removeAt(0);
  }

  final sections = <_RawSection>[];

  final preambleEnd = headings.isEmpty ? lines.length : headings.first;
  final preamble = lines.sublist(0, preambleEnd).join('\n').trim();
  if (headings.isEmpty || EpubParserService.countWords(preamble) >= 20) {
    sections.add(_RawSection('', preamble));
  }

  for (var i = 0; i < headings.length; i++) {
    final start = headings[i];
    final end = i + 1 < headings.length ? headings[i + 1] : lines.length;
    sections.add(_RawSection(
      titleOf(start),
      lines.sublist(start + 1, end).join('\n').trim(),
    ));
  }

  return _Split(documentTitle, sections);
}

/// Rebuilds paragraphs from lines.
///
/// A text file is either wrapped at a fixed width, with a blank line between
/// paragraphs, or has one long line per paragraph. The first kind has to be
/// joined back up; left alone, every line break shows on screen and the
/// narration cannot tell a paragraph from a line.
String unwrapParagraphs(String text) {
  final lines = text.split('\n');
  final filled = lines.where((line) => line.trim().isNotEmpty).toList();
  if (filled.isEmpty) return '';

  final hasBlankLines = lines.any((line) => line.trim().isEmpty);
  final inWrapBand =
      filled.where((line) => line.length >= 40 && line.length <= 90).length;
  final overlong = filled.where((line) => line.length > 120).length;
  final hardWrapped = hasBlankLines &&
      overlong * 10 < filled.length &&
      inWrapBand * 2 >= filled.length;

  if (!hardWrapped) {
    return filled.map((line) => line.trim()).join('\n\n');
  }

  final paragraphs = <String>[];
  final current = <String>[];

  void flush() {
    if (current.isEmpty) return;
    paragraphs.add(current.join(' '));
    current.clear();
  }

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      flush();
    } else {
      current.add(trimmed);
    }
  }
  flush();

  return paragraphs.join('\n\n');
}

List<TextSection> _splitBySize(String text, String partLabel) {
  final sections = <TextSection>[];
  final current = <String>[];
  var words = 0;

  void flush() {
    if (current.isEmpty) return;
    sections.add(
      TextSection('$partLabel ${sections.length + 1}', current.join('\n\n')),
    );
    current.clear();
    words = 0;
  }

  for (final paragraph in text.split('\n\n')) {
    current.add(paragraph);
    words += EpubParserService.countWords(paragraph);
    if (words >= _wordsPerPart) flush();
  }
  flush();

  return sections;
}
