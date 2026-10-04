/// Turns the text shown on screen into the text handed to the TTS engine.
///
/// The two used to be the same string. They cannot stay that way once the
/// narration skips a footnote marker, expands "dl." to "domnul" or respells a
/// name: the engine reports the word it is on as offsets into what it was
/// given, and the highlight needs offsets into what is displayed. Every
/// change made here is therefore recorded, so a position in the spoken text
/// can always be traced back to the characters it came from.
library;

import '../models/pronunciation.dart';
import 'dialogue_detector.dart';
import 'romanian_text.dart';
import 'text_chunker.dart';

/// Replaces `source[start, end)` with [replacement] when speaking.
class SpeechEdit {
  final int start;
  final int end;
  final String replacement;

  /// Lower wins when two edits start at the same character.
  final int priority;

  const SpeechEdit(this.start, this.end, this.replacement, {this.priority = 0});
}

class _Span {
  final int srcStart;
  final int srcEnd;
  final int dstStart;
  final int dstEnd;

  const _Span(this.srcStart, this.srcEnd, this.dstStart, this.dstEnd);
}

/// Translates offsets in the spoken text back to the source text.
class OffsetMap {
  final List<_Span> _spans;

  const OffsetMap._(this._spans);

  static const OffsetMap identity = OffsetMap._([]);

  /// The source range that produced `spoken[start, end)`. A range that falls
  /// inside a replacement maps to the whole of what was replaced, so the
  /// highlight covers "dl." while the engine says "domnul".
  (int, int) toSource(int start, int end) {
    return (_mapStart(start), _mapEnd(end));
  }

  int _mapStart(int offset) {
    _Span? span;
    for (final candidate in _spans) {
      if (candidate.dstStart > offset) break;
      span = candidate;
    }
    if (span == null) return offset;
    if (offset < span.dstEnd) return span.srcStart;
    return span.srcEnd + (offset - span.dstEnd);
  }

  /// An end offset sitting exactly where an edit begins belongs to the text
  /// before it, which is why the comparison here is strict and the one in
  /// [_mapStart] is not.
  int _mapEnd(int offset) {
    _Span? span;
    for (final candidate in _spans) {
      if (candidate.dstStart >= offset) break;
      span = candidate;
    }
    if (span == null) return offset;
    if (offset <= span.dstEnd) return span.srcEnd;
    return span.srcEnd + (offset - span.dstEnd);
  }
}

class SpokenText {
  final String text;
  final OffsetMap map;

  const SpokenText(this.text, this.map);
}

/// Applies [edits] to [source]. Where two overlap, the one that starts first
/// is kept and the other dropped.
SpokenText applyEdits(String source, List<SpeechEdit> edits) {
  if (edits.isEmpty) return SpokenText(source, OffsetMap.identity);

  final sorted = List<SpeechEdit>.from(edits)
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.priority.compareTo(b.priority);
    });

  final buffer = StringBuffer();
  final spans = <_Span>[];
  var cursor = 0;

  for (final edit in sorted) {
    if (edit.start < cursor) continue;

    buffer.write(source.substring(cursor, edit.start));
    final dstStart = buffer.length;
    buffer.write(edit.replacement);
    spans.add(_Span(edit.start, edit.end, dstStart, buffer.length));
    cursor = edit.end;
  }
  buffer.write(source.substring(cursor));

  return SpokenText(buffer.toString(), OffsetMap._(spans));
}

/// What the speech rules need to know about the book being read.
class SpeechOptions {
  /// Primary language subtag of the book, or null when unknown.
  final String? language;

  final bool skipFootnotes;
  final bool skipUrls;

  /// Drop page numbers and running headers. Only meaningful for text that
  /// came out of a PDF, where they are mixed into the body.
  final bool skipPageFurniture;

  final bool expandAbbreviations;
  final bool romanNumerals;

  final List<Pronunciation> pronunciations;

  /// Keys from [findRepeatedLines] for the chapter being read.
  final Set<String> repeatedLines;

  const SpeechOptions({
    this.language,
    this.skipFootnotes = false,
    this.skipUrls = false,
    this.skipPageFurniture = false,
    this.expandAbbreviations = false,
    this.romanNumerals = false,
    this.pronunciations = const [],
    this.repeatedLines = const {},
  });
}

const int _priorityFurniture = 0;
const int _priorityUrl = 1;
const int _priorityFootnote = 2;
const int _priorityPronunciation = 3;
const int _priorityAbbreviation = 4;
const int _priorityRoman = 5;
const int _priorityLineBreak = 6;

/// Builds the string to speak for [source] and the map back to it.
SpokenText toSpokenText(String source, SpeechOptions options) {
  // Length-preserving, so it can be done up front without an edit each.
  final text =
      options.language == 'ro' ? normalizeRomanianDiacritics(source) : source;

  final edits = <SpeechEdit>[];

  if (options.skipPageFurniture) {
    _addFurnitureEdits(text, options.repeatedLines, edits);
  }
  if (options.skipUrls) {
    _addDeletions(text, _url, _priorityUrl, edits);
  }
  if (options.skipFootnotes) {
    for (final pattern in _footnotePatterns) {
      _addDeletions(text, pattern, _priorityFootnote, edits);
    }
  }

  for (final entry in options.pronunciations) {
    if (!entry.appliesTo(options.language)) continue;
    if (entry.pattern.trim().isEmpty) continue;
    for (final match in entry.regex.allMatches(text)) {
      edits.add(SpeechEdit(
        match.start,
        match.end,
        entry.replacement,
        priority: _priorityPronunciation,
      ));
    }
  }

  if (options.expandAbbreviations) {
    _addAbbreviationEdits(text, options.language, edits);
  }
  if (options.romanNumerals) {
    _addRomanNumeralEdits(text, edits);
  }

  _addLineBreakEdits(text, options.language, edits);

  if (edits.isEmpty && identical(text, source)) {
    return SpokenText(source, OffsetMap.identity);
  }
  return applyEdits(text, edits);
}

void _addDeletions(
  String text,
  RegExp pattern,
  int priority,
  List<SpeechEdit> edits,
) {
  for (final match in pattern.allMatches(text)) {
    if (match.end > match.start) {
      edits.add(SpeechEdit(match.start, match.end, '', priority: priority));
    }
  }
}

// ---------------------------------------------------------------- web links

final RegExp _url = RegExp(
  r'(?:https?://|www\.)[^\s<>"”»)\]]+',
  caseSensitive: false,
);

// ---------------------------------------------------------------- footnotes

final List<RegExp> _footnotePatterns = [
  // [12], [*]
  RegExp(r'\[(?:\d{1,3}|\*+)\]'),
  // Superscript digits after a word or its punctuation. "m²" and "km²" are
  // kept by requiring three letters before the mark.
  RegExp(
    '(?<=\\p{L}{3}|[.,;:!?"”’»)])[\u00B9\u00B2\u00B3\u2070\u2074-\u2079]+',
    unicode: true,
  ),
  // A reference number glued to the end of a sentence: `history.12 The`.
  // Reference abbreviations are excluded, because "art.5" and "pag.47" are
  // written exactly like that in Romanian.
  RegExp(
    r'(?<!\b(?:alin|aprox|circa|pag|vol|cap|fig|art|nr|no|pp|ch)\.)'
    '(?<=\\p{Ll}{4}[.,;:!?]["”’»)]?)\\d{1,3}(?=\\s|\$)',
    unicode: true,
  ),
  // Daggers, and asterisks hanging off the end of a word.
  RegExp('[†‡]'),
  RegExp('(?<=[\\p{L}.,;:!?"”’»)])\\*{1,3}', unicode: true),
];

// ------------------------------------------------------- page numbers, headers

final RegExp _pageNumberLine = RegExp(r'^(?:[-–—]\s*)?\d{1,4}(?:\s*[-–—])?$');
final RegExp _pageLabelLine = RegExp(
  r'^(?:page|pagina|pag\.?|p\.)\s*\d{1,4}(?:\s*(?:of|din|/)\s*\d{1,4})?$',
  caseSensitive: false,
);
final RegExp _digits = RegExp(r'\d+');
final RegExp _whitespace = RegExp(r'\s+');
final RegExp _letter = RegExp(r'\p{L}', unicode: true);
final RegExp _closesClause = RegExp(r'[.!?…:;,"”»]$');

/// The form a line is compared in. Digits are blanked so "Dune | 46" and
/// "Dune | 47" count as the same running header.
String furnitureKey(String line) {
  return line
      .trim()
      .toLowerCase()
      .replaceAll(_digits, '#')
      .replaceAll(_whitespace, ' ');
}

/// Short lines that turn up three or more times in one chapter of a PDF:
/// the book title or chapter name printed at the top of every page.
///
/// Dropping a line loses text for good, so this errs towards reading a header
/// aloud rather than towards silencing the book. A line only counts if it is
/// clearly shorter than the lines of body text around it, which a header is
/// and a line from the middle of a paragraph is not; and a line that ends a
/// clause is never counted, which keeps a refrain, or a short line of
/// dialogue that happens to recur, from being silenced.
Set<String> findRepeatedLines(String chapterText) {
  final lines = [
    for (final line in chapterText.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) return const {};

  final lengths = [for (final line in lines) line.length]..sort();
  final typicalLength = lengths[lengths.length ~/ 2];
  final longest = (typicalLength * 0.75).floor();

  final counts = <String, int>{};

  for (final trimmed in lines) {
    if (trimmed.length < 4 || trimmed.length > 60) continue;
    if (trimmed.length > longest) continue;
    if (!_letter.hasMatch(trimmed)) continue;
    if (_closesClause.hasMatch(trimmed)) continue;

    final key = furnitureKey(trimmed);
    counts[key] = (counts[key] ?? 0) + 1;
  }

  return {
    for (final entry in counts.entries)
      if (entry.value >= 3) entry.key,
  };
}

void _addFurnitureEdits(
  String text,
  Set<String> repeatedLines,
  List<SpeechEdit> edits,
) {
  var lineStart = 0;
  while (lineStart <= text.length) {
    var lineEnd = text.indexOf('\n', lineStart);
    if (lineEnd == -1) lineEnd = text.length;

    final trimmed = text.substring(lineStart, lineEnd).trim();
    if (trimmed.isNotEmpty) {
      final isFurniture = _pageNumberLine.hasMatch(trimmed) ||
          _pageLabelLine.hasMatch(trimmed) ||
          (repeatedLines.isNotEmpty &&
              repeatedLines.contains(furnitureKey(trimmed)));
      if (isFurniture) {
        // The line break goes with it, so the text either side is joined by
        // the one break that was already there.
        edits.add(SpeechEdit(
          lineStart,
          lineEnd < text.length ? lineEnd + 1 : lineEnd,
          '',
          priority: _priorityFurniture,
        ));
      }
    }

    lineStart = lineEnd + 1;
  }
}

// ------------------------------------------------------------ abbreviations

/// A set of abbreviations for one language, compiled into three patterns.
class _AbbreviationSet {
  /// Written with a full stop: "dl.", "etc.", "e.g.".
  final Map<String, String> dotted;

  /// Dotted abbreviations that can end a sentence. Their full stop is kept
  /// when a new sentence follows, so the pause is not lost with it.
  final Set<String> terminal;

  /// Only abbreviations when a number follows: "nr. 5", "p. 47". On their own
  /// "no." and "art." end English sentences perfectly normally.
  final Map<String, String> beforeNumber;

  /// Written without a full stop: "d-l", "d-na".
  final Map<String, String> undotted;

  late final RegExp _dottedPattern = _compile(dotted.keys, suffix: r'\.');
  late final RegExp _numberPattern = _compile(beforeNumber.keys, suffix: r'\.');
  late final RegExp? _undottedPattern = undotted.isEmpty
      ? null
      : _compile(undotted.keys, suffix: r'(?![\p{L}\p{N}-])');

  late final Map<String, String> _dottedByKey = _byKey(dotted);
  late final Map<String, String> _numberByKey = _byKey(beforeNumber);
  late final Map<String, String> _undottedByKey = _byKey(undotted);
  late final Set<String> _terminalKeys = terminal.map(_key).toSet();

  _AbbreviationSet({
    required this.dotted,
    this.terminal = const {},
    this.beforeNumber = const {},
    this.undotted = const {},
  });

  /// Longest first, so "ș.a.m.d" is tried before "ș.a".
  static RegExp _compile(Iterable<String> keys, {required String suffix}) {
    final sorted = keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final alternatives = sorted
        .map((key) => RegExp.escape(key)
            // "op. cit" is also written "op.cit"; "et al" is never "etal".
            .replaceAll(r'\. ', r'\.\s*')
            .replaceAll(' ', r'\s+'))
        .join('|');
    // The leading full stop in the lookbehind keeps "e.n" from matching
    // inside "î.e.n".
    return RegExp(
      '(?<![\\p{L}\\p{N}.])(?:$alternatives)$suffix',
      caseSensitive: false,
      unicode: true,
    );
  }

  static Map<String, String> _byKey(Map<String, String> source) =>
      {for (final entry in source.entries) _key(entry.key): entry.value};

  /// Case and spacing are folded away, so "Op.cit" finds "op. cit".
  static String _key(String matched) =>
      matched.toLowerCase().replaceAll(_whitespace, '');
}

final _AbbreviationSet _romanianAbbreviations = _AbbreviationSet(
  dotted: {
    'ș.a.m.d': 'și așa mai departe',
    'ș.a': 'și altele',
    'd.hr': 'după Hristos',
    'î.hr': 'înainte de Hristos',
    'd.chr': 'după Hristos',
    'î.chr': 'înainte de Hristos',
    'î.e.n': 'înaintea erei noastre',
    'e.n': 'era noastră',
    'a.c': 'anul curent',
    'etc': 'et cetera',
    'dl': 'domnul',
    'dlui': 'domnului',
    'dna': 'doamna',
    'dnei': 'doamnei',
    'dra': 'domnișoara',
    'dvs': 'dumneavoastră',
    'dv': 'dumneavoastră',
    'dr': 'doctor',
    'prof': 'profesor',
    'str': 'strada',
    'bd': 'bulevardul',
    'jud': 'județul',
    'aprox': 'aproximativ',
    'cca': 'circa',
    'ex': 'exemplu',
    'op. cit': 'opera citată',
    'n.a': 'nota autorului',
    'n.t': 'nota traducătorului',
    'n.tr': 'nota traducătorului',
    'n.red': 'nota redacției',
    'mil': 'milioane',
    'mld': 'miliarde',
  },
  terminal: {
    'ș.a.m.d', 'ș.a', 'd.hr', 'î.hr', 'd.chr', 'î.chr', 'î.e.n', 'e.n', 'a.c',
    'etc',
  },
  beforeNumber: {
    'nr': 'numărul',
    'pag': 'pagina',
    'p': 'pagina',
    'pp': 'paginile',
    'vol': 'volumul',
    'cap': 'capitolul',
    'art': 'articolul',
    'alin': 'alineatul',
    'fig': 'figura',
  },
  undotted: {
    'd-l': 'domnul',
    'd-lui': 'domnului',
    'd-na': 'doamna',
    'd-nei': 'doamnei',
    'd-ra': 'domnișoara',
  },
);

/// English voices already read "Mr.", "Dr." and "St." correctly, so only the
/// scholarly shorthand they stumble over is listed.
final _AbbreviationSet _englishAbbreviations = _AbbreviationSet(
  dotted: {
    'e.g': 'for example',
    'i.e': 'that is',
    'vs': 'versus',
    'cf': 'compare',
    'viz': 'namely',
    'approx': 'approximately',
    'etc': 'et cetera',
    'et al': 'and others',
    'ibid': 'ibidem',
  },
  terminal: {'etc', 'et al', 'ibid'},
  beforeNumber: {
    'no': 'number',
    'nos': 'numbers',
    'p': 'page',
    'pp': 'pages',
    'vol': 'volume',
    'ch': 'chapter',
    'chap': 'chapter',
    'fig': 'figure',
    'figs': 'figures',
    'sec': 'section',
    'ca': 'circa',
  },
);

final RegExp _startsNewSentence = RegExp(r'^\s+\p{Lu}', unicode: true);
final RegExp _numberFollows = RegExp(r'^\s*\d');

/// Case-sensitive on purpose, and at least two letters: "no. I think" must
/// not become "number I think".
final RegExp _romanFollows = RegExp(
  r'^\s*[IVXLC]{2,}(?![\p{L}\p{N}])',
  unicode: true,
);

void _addAbbreviationEdits(
  String text,
  String? language,
  List<SpeechEdit> edits,
) {
  final _AbbreviationSet set;
  if (language == 'ro') {
    set = _romanianAbbreviations;
  } else if (language == 'en') {
    set = _englishAbbreviations;
  } else {
    return;
  }

  for (final match in set._dottedPattern.allMatches(text)) {
    // The match includes the final full stop; the key does not.
    final key = _AbbreviationSet._key(
      text.substring(match.start, match.end - 1),
    );
    final expansion = set._dottedByKey[key];
    if (expansion == null) continue;

    final rest = text.substring(match.end);
    final endsSentence = set._terminalKeys.contains(key) &&
        (rest.trim().isEmpty || _startsNewSentence.hasMatch(rest));

    edits.add(SpeechEdit(
      match.start,
      match.end,
      endsSentence ? '$expansion.' : expansion,
      priority: _priorityAbbreviation,
    ));
  }

  for (final match in set._numberPattern.allMatches(text)) {
    final key = _AbbreviationSet._key(
      text.substring(match.start, match.end - 1),
    );
    final expansion = set._numberByKey[key];
    if (expansion == null) continue;

    final rest = text.substring(match.end);
    if (!_numberFollows.hasMatch(rest) && !_romanFollows.hasMatch(rest)) {
      continue;
    }

    edits.add(SpeechEdit(
      match.start,
      match.end,
      expansion,
      priority: _priorityAbbreviation,
    ));
  }

  final undotted = set._undottedPattern;
  if (undotted != null) {
    for (final match in undotted.allMatches(text)) {
      final expansion =
          set._undottedByKey[_AbbreviationSet._key(match.group(0)!)];
      if (expansion == null) continue;
      edits.add(SpeechEdit(
        match.start,
        match.end,
        expansion,
        priority: _priorityAbbreviation,
      ));
    }
  }
}

// ----------------------------------------------------------- Roman numerals

final RegExp _validRoman = RegExp(
  r'^M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})$',
);

/// A numeral after a word that announces one: "Chapter IV", "Capitolul IV",
/// "secolul XIX". Without the keyword "MI" and "DC" are just words.
final RegExp _romanAfterKeyword = RegExp(
  r'(?<![\p{L}])(?:chapter|capitolul|capitol|cap\.|part|partea|book|cartea|'
  r'volume|volumul|vol\.|tomul|tom|act|actul|scene|scena|section|secțiunea|'
  r'secolul|secolului|secolele|sec\.|canto|cântul)\s+([IVXLCDM]+)'
  r'(?![\p{L}\p{N}])',
  caseSensitive: false,
  unicode: true,
);

/// Single letters that are labels far more often than numbers: "Part C",
/// "Section D".
const Set<String> _letterLabels = {'L', 'C', 'D', 'M'};

final RegExp _lineStartBefore = RegExp(r'(?:^|\n)[ \t]*$');

/// Romanian ordinals: "al XIV-lea", "a II-a".
final RegExp _romanOrdinal = RegExp(
  r'(?<![\p{L}])(?:al|a)\s+([IVXLCDM]+)(?=-(?:lea|a)(?![\p{L}]))',
  unicode: true,
);

/// A numeral standing alone on its line is a chapter heading.
final RegExp _romanAlone = RegExp(
  r'^[ \t]*([IVXLC]+)\.?[ \t]*$',
  multiLine: true,
);

/// The value of a Roman numeral, or null when [text] is not a well-formed
/// one. Case matters: the keyword patterns ignore case, and "part vi" must
/// not turn into "part 6".
int? romanToInt(String text) {
  if (text.isEmpty || !_validRoman.hasMatch(text)) return null;

  const values = {
    'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100, 'D': 500, 'M': 1000,
  };

  var total = 0;
  for (var i = 0; i < text.length; i++) {
    final value = values[text[i]]!;
    final next = i + 1 < text.length ? values[text[i + 1]]! : 0;
    total += value < next ? -value : value;
  }
  return total;
}

void _addRomanNumeralEdits(String text, List<SpeechEdit> edits) {
  void replaceNumeral(RegExpMatch match) {
    final numeral = match.group(1)!;
    final value = romanToInt(numeral);
    if (value == null) return;

    // The numeral is the last thing in every pattern's consumed text.
    final start = match.end - numeral.length;
    edits.add(SpeechEdit(
      start,
      match.end,
      '$value',
      priority: _priorityRoman,
    ));
  }

  for (final match in _romanAfterKeyword.allMatches(text)) {
    final numeral = match.group(1)!;
    if (_letterLabels.contains(numeral)) continue;

    // "I" after a keyword is a numeral in a heading and a pronoun anywhere
    // else: "Book I" against "the book I read".
    if (numeral == 'I' &&
        !_lineStartBefore.hasMatch(text.substring(0, match.start))) {
      continue;
    }
    replaceNumeral(match);
  }

  _romanOrdinal.allMatches(text).forEach(replaceNumeral);

  // Headings do not run into the hundreds, and capping them keeps a line
  // that just says "MIX" or "CD" as it is.
  for (final match in _romanAlone.allMatches(text)) {
    final numeral = match.group(1)!;
    if (_letterLabels.contains(numeral)) continue;
    final value = romanToInt(numeral);
    if (value == null || value > 100) continue;
    final start = text.indexOf(numeral, match.start);
    edits.add(SpeechEdit(
      start,
      start + numeral.length,
      '$value',
      priority: _priorityRoman,
    ));
  }
}

// --------------------------------------------------------------- line breaks

/// A word split across two lines by the typesetter, as PDF extraction leaves
/// it: "impor-\ntant".
final RegExp _hyphenBreak = RegExp(
  r'(?<=\p{L})[-\u00AD][ \t]*\n[ \t]*(?=\p{Ll})',
  unicode: true,
);
final RegExp _softHyphen = RegExp('\u00AD');
final RegExp _softBreak = RegExp(r'[ \t]*\n[ \t\n]*');
final RegExp _lettersBefore = RegExp(r'\p{L}+$', unicode: true);
final RegExp _lettersAfter = RegExp(r'^\p{L}+', unicode: true);

/// Romanian prepositions that are always written with a hyphen before the
/// article: "într-o", "dintr-un", "printr-o".
const Set<String> _romanianHyphenPrefixes = {'într', 'dintr', 'printr'};

void _addLineBreakEdits(String text, String? language, List<SpeechEdit> edits) {
  if (!text.contains('\n') && !text.contains('\u00AD')) return;

  for (final match in _hyphenBreak.allMatches(text)) {
    edits.add(SpeechEdit(
      match.start,
      match.end,
      _keepsHyphen(text, match, language) ? '-' : '',
      priority: _priorityLineBreak,
    ));
  }

  for (final match in _softHyphen.allMatches(text)) {
    edits.add(SpeechEdit(
      match.start,
      match.end,
      '',
      priority: _priorityLineBreak + 1,
    ));
  }

  // A line break inside a sentence is layout, not a pause.
  for (final match in _softBreak.allMatches(text)) {
    edits.add(SpeechEdit(
      match.start,
      match.end,
      ' ',
      priority: _priorityLineBreak + 1,
    ));
  }
}

/// Romanian hyphenates real words — "s-a", "într-o", "dă-mi" — and those have
/// to keep their hyphen when one falls at the end of a line. They are
/// recognisable by the short piece on one side; a word broken by the
/// typesetter is split near its middle.
bool _keepsHyphen(String text, RegExpMatch match, String? language) {
  if (language != 'ro') return false;
  if (text[match.start] == '\u00AD') return false;

  final before =
      _lettersBefore.firstMatch(text.substring(0, match.start))?.group(0) ?? '';
  final after =
      _lettersAfter.firstMatch(text.substring(match.end))?.group(0) ?? '';

  return before.length <= 2 ||
      after.length <= 2 ||
      _romanianHyphenPrefixes.contains(before.toLowerCase());
}

// ------------------------------------------------------------------ segments

final RegExp _speakable = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// One utterance: a piece of a chunk, as the engine will be given it.
class SpeechSegment {
  final String text;

  /// True for quoted speech, which may be read at a different pitch.
  final bool isDialogue;

  /// Where this segment's source begins inside the chunk's text.
  final int sourceStart;

  final OffsetMap map;

  const SpeechSegment({
    required this.text,
    required this.isDialogue,
    required this.sourceStart,
    required this.map,
  });

  /// Converts a word range reported by the engine into a range of the chunk
  /// as displayed.
  (int, int) toChunkRange(int spokenStart, int spokenEnd) {
    final (start, end) = map.toSource(spokenStart, spokenEnd);
    return (sourceStart + start, sourceStart + end);
  }
}

/// Splits [chunk] into the utterances that narrate it.
///
/// There is one segment per chunk unless [dialogue] cuts across it, in which
/// case speech and narration become separate utterances so each can have its
/// own pitch. A piece with nothing pronounceable in it — a row of asterisks,
/// a page number, a lone quotation mark — produces no segment at all, and an
/// empty result means the chunk should be skipped.
List<SpeechSegment> buildSpeech(
  TextChunk chunk,
  SpeechOptions options, {
  List<DialogueRange> dialogue = const [],
}) {
  final pieces = <(int, int, bool)>[];
  final length = chunk.text.length;

  var cursor = 0;
  for (final range in dialogue) {
    if (range.end <= chunk.start) continue;
    if (range.start >= chunk.end) break;

    final start = (range.start - chunk.start).clamp(0, length);
    final end = (range.end - chunk.start).clamp(0, length);
    if (start > cursor) pieces.add((cursor, start, false));
    if (end > start) pieces.add((start, end, true));
    cursor = end;
  }
  if (cursor < length) pieces.add((cursor, length, false));

  final segments = <SpeechSegment>[];
  for (final (start, end, isDialogue) in pieces) {
    final spoken = toSpokenText(chunk.text.substring(start, end), options);
    if (!_speakable.hasMatch(spoken.text)) continue;

    segments.add(SpeechSegment(
      text: spoken.text,
      isDialogue: isDialogue,
      sourceStart: start,
      map: spoken.map,
    ));
  }

  return segments;
}
