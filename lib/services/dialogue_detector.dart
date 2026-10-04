/// Finds the stretches of a chapter that are somebody speaking, so they can be
/// read in a slightly different voice from the narration around them.
///
/// English marks speech with quotation marks. Romanian mostly does not: a line
/// of dialogue opens with a dash, and a second dash sets off the narrator's
/// aside ("— Vino! — strigă el. — Plouă."). Both conventions are handled.
library;

/// A half-open span of chapter text, in the same offsets as `TextChunk`.
class DialogueRange {
  final int start;
  final int end;

  const DialogueRange(this.start, this.end);

  @override
  String toString() => 'DialogueRange($start, $end)';
}

/// An unclosed quote stops counting as speech after this many characters. A
/// stray opening mark would otherwise turn the rest of the chapter into
/// dialogue.
const int _maxOpenQuote = 1500;

final RegExp _blockBreak = RegExp(r'\n[ \t]*\n');
final RegExp _spacedDash = RegExp(r'\s[—–―]\s');
final RegExp _spacedDashOrHyphen = RegExp(r'\s[-—–―]\s');
final RegExp _endsSentence = RegExp(r'[.!?…]["”»’)]*\s*$');
final RegExp _wordish = RegExp(r'[\p{L}\p{N}]+', unicode: true);
final RegExp _endsLikeSpeech = RegExp(r'[.,!?…;:—–-]$');

/// Returns the spoken stretches of [text], in order and never overlapping.
///
/// [language] is a primary subtag. Only Romanian treats a plain hyphen at the
/// start of a line as a dialogue dash; in an English book that is a bullet.
List<DialogueRange> findDialogue(String text, {String? language}) {
  final ranges = <DialogueRange>[];
  final hyphenOpensDialogue = language == 'ro';

  var blockStart = 0;
  for (final gap in _blockBreak.allMatches(text)) {
    _scanBlock(text, blockStart, gap.start, hyphenOpensDialogue, ranges);
    blockStart = gap.end;
  }
  _scanBlock(text, blockStart, text.length, hyphenOpensDialogue, ranges);

  return ranges;
}

/// Quote state is kept per block and dropped at the blank line that ends it.
/// A speech that runs over several paragraphs reopens its quote at the start
/// of each one, so nothing is lost by not carrying it across.
void _scanBlock(
  String text,
  int start,
  int end,
  bool hyphenOpensDialogue,
  List<DialogueRange> ranges,
) {
  String? opener;
  var openedAt = 0;
  var atLineStart = true;

  var i = start;
  while (i < end) {
    final char = text[i];

    if (char == '\n') {
      atLineStart = true;
      i++;
      continue;
    }

    if (atLineStart) {
      if (char == ' ' || char == '\t') {
        i++;
        continue;
      }
      atLineStart = false;

      if (opener == null && _opensDashLine(text, i, end, hyphenOpensDialogue)) {
        final speechEnd = _dashSpeechEnd(text, i, end, hyphenOpensDialogue);
        _scanDashLine(text, i, speechEnd, ranges);
        i = speechEnd;
        continue;
      }
    }

    if (opener == null) {
      if (_isOpener(char)) {
        opener = char;
        openedAt = i;
      }
    } else if (_closes(opener, char)) {
      _addQuote(text, openedAt, i + 1, ranges);
      opener = null;
    }

    i++;
  }

  // A typographic opening mark with no partner means the speech ran to the
  // end of the paragraph. A straight one is as likely to be an inch mark.
  if (opener != null && opener != '"') {
    final limit = openedAt + _maxOpenQuote;
    _addQuote(text, openedAt, limit < end ? limit : end, ranges);
  }
}

bool _opensDashLine(String text, int index, int end, bool hyphenOpensDialogue) {
  final char = text[index];
  if (char == '—' || char == '–' || char == '―') return true;
  if (char != '-' || !hyphenOpensDialogue) return false;

  // "- Bună ziua" is speech; "-ul" or "-5" is not.
  return index + 1 < end && text[index + 1] == ' ';
}

/// Where the speech opened by the dash at [start] stops.
///
/// Normally that is the end of the line. Text taken from a PDF keeps the
/// printed line breaks, though, so one spoken paragraph arrives as several
/// lines; a line that stops short of a full stop is taken to carry on into
/// the next, unless the next opens a speech of its own.
int _dashSpeechEnd(String text, int start, int end, bool hyphenOpensDialogue) {
  var lineEnd = text.indexOf('\n', start);
  if (lineEnd == -1 || lineEnd > end) return end;

  while (lineEnd < end) {
    if (_endsSentence.hasMatch(text.substring(start, lineEnd))) break;

    var next = lineEnd + 1;
    while (next < end && (text[next] == ' ' || text[next] == '\t')) {
      next++;
    }
    if (next >= end) break;
    if (_opensDashLine(text, next, end, hyphenOpensDialogue)) break;

    final nextEnd = text.indexOf('\n', next);
    lineEnd = nextEnd == -1 || nextEnd > end ? end : nextEnd;
  }

  return lineEnd;
}

/// Speech and narrator alternate at every dash that has a space either side.
/// In a line opened by a plain hyphen, a spaced hyphen counts as well: text
/// typed without typographic dashes uses the one character for both.
void _scanDashLine(
  String text,
  int start,
  int end,
  List<DialogueRange> ranges,
) {
  var speaking = true;
  var from = start;
  final handover = text[start] == '-' ? _spacedDashOrHyphen : _spacedDash;

  for (final dash in handover.allMatches(text.substring(start, end))) {
    final at = start + dash.start;
    if (speaking && _hasWords(text, from, at)) {
      ranges.add(DialogueRange(from, at));
    }
    speaking = !speaking;
    from = at;
  }

  if (speaking && _hasWords(text, from, end)) {
    ranges.add(DialogueRange(from, end));
  }
}

/// Short quoted phrases are usually a title or a term being singled out —
/// he called it "the Rock" — rather than something said aloud. Speech is
/// longer, or ends in the punctuation that closes a spoken clause.
void _addQuote(String text, int start, int end, List<DialogueRange> ranges) {
  if (end - start < 2) return;

  final inner = text.substring(start + 1, end).trimRight();
  final body = inner.isNotEmpty && _isCloserChar(inner[inner.length - 1])
      ? inner.substring(0, inner.length - 1).trimRight()
      : inner;
  if (body.isEmpty) return;

  final words = _wordish.allMatches(body).length;
  if (words == 0) return;
  if (words < 3 && !_endsLikeSpeech.hasMatch(body)) return;

  ranges.add(DialogueRange(start, end));
}

bool _hasWords(String text, int start, int end) =>
    start < end && _wordish.hasMatch(text.substring(start, end));

bool _isOpener(String char) =>
    char == '“' || char == '„' || char == '«' || char == '"';

bool _isCloserChar(String char) =>
    char == '”' || char == '“' || char == '»' || char == '"';

bool _closes(String opener, String char) {
  switch (opener) {
    case '“':
      return char == '”';
    case '„':
      // Romanian closes with ” and German with “.
      return char == '”' || char == '“';
    case '«':
      return char == '»';
    default:
      return char == '"';
  }
}
