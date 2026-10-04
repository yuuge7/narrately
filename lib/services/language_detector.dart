/// Tells Romanian from English by the small words each language cannot do
/// without.
///
/// PDF and plain-text books carry no language of their own, and an EPUB's
/// metadata is often wrong: a Romanian book converted with default settings
/// routinely claims to be English. Either way the wrong voice reads it.
///
/// Only these two languages are recognised. Anything else returns null, and
/// the caller keeps whatever it already knew.
library;

import 'romanian_text.dart';

/// Compared with the diacritics folded away, so text typed without them still
/// matches. Words that are also common in French, Spanish, Italian or
/// Portuguese ("de", "la", "un", "se", "ce", "era", "lui") are left out on
/// purpose: they would make every Romance-language book look Romanian.
const Set<String> _romanianWords = {
  'din', 'care', 'pentru', 'sau', 'sunt', 'fost', 'acest', 'aceasta',
  'acesta', 'aceste', 'dupa', 'pana', 'fara', 'cand', 'foarte', 'intr',
  'despre', 'intre', 'insa', 'decat', 'doar', 'atunci', 'acum', 'aici',
  'toate', 'nimic', 'ceva', 'fiecare', 'fiind', 'inca', 'nu', 'pe', 'cu',
  'chiar', 'numai', 'astfel', 'totusi', 'catre', 'langa', 'peste', 'asta',
  'avea', 'erau', 'spus', 'zise', 'apoi', 'deci', 'daca', 'fiindca', 'nici',
  'asa', 'ceea', 'cele', 'cei', 'unei', 'unui', 'avut', 'putea', 'trebuie',
  'poate', 'mult', 'iar', 'ori', 'prin', 'dintre', 'spre',
};

/// "in", "a", "an", "am" and "me" are left out: each is also a common word in
/// Romanian or in a language this must not mistake for English.
const Set<String> _englishWords = {
  'the', 'and', 'of', 'to', 'that', 'was', 'he', 'it', 'his', 'with', 'for',
  'as', 'had', 'is', 'you', 'not', 'be', 'her', 'at', 'by', 'which', 'have',
  'from', 'this', 'but', 'they', 'she', 'were', 'are', 'would', 'there',
  'their', 'what', 'when', 'been', 'one', 'all', 'we', 'my', 'him', 'them',
  'said', 'into', 'could', 'who', 'will', 'your', 'if', 'out', 'so', 'up',
};

final RegExp _word = RegExp(r'\p{L}+', unicode: true);
final RegExp _romanianOnlyLetter = RegExp('[ășț]');

const int _sampleLength = 6000;
const int _minimumWords = 30;

/// Returns "ro", "en", or null when the text is too short or is neither.
String? detectLanguage(String text) {
  final sample = text.length > _sampleLength
      ? text.substring(0, _sampleLength)
      : text;
  final normalized = normalizeRomanianDiacritics(sample).toLowerCase();

  var words = 0;
  var romanian = 0;
  var english = 0;
  var romanianLetters = 0;

  for (final match in _word.allMatches(normalized)) {
    final word = match.group(0)!;
    words++;

    if (_englishWords.contains(word)) english++;
    if (_romanianOnlyLetter.hasMatch(word)) romanianLetters++;
    if (_romanianWords.contains(foldRomanianDiacritics(word))) romanian++;
  }

  if (words < _minimumWords) return null;

  // ă, ș and ț exist in no other language this is likely to meet, so a text
  // full of them is Romanian even if its vocabulary is unusual.
  final romanianScore = romanian + romanianLetters * 0.5;
  final englishScore = english.toDouble();

  // The density floors are what keep other languages out: running English is
  // about a third function words, running Romanian about a sixth, and a
  // French or German page scores a few percent on either list.
  if (romanianScore >= words * 0.08 && romanianScore >= englishScore * 2) {
    return 'ro';
  }
  if (englishScore >= words * 0.12 && englishScore >= romanianScore * 2) {
    return 'en';
  }
  return null;
}

/// Samples several chapters rather than only the first, which is often a
/// title page, a dedication or a foreword in another language.
String? detectBookLanguage(List<String> chapterTexts) {
  if (chapterTexts.isEmpty) return null;

  const samples = 4;
  final step = chapterTexts.length <= samples
      ? 1
      : chapterTexts.length ~/ samples;

  final buffer = StringBuffer();
  for (var i = 0; i < chapterTexts.length; i += step) {
    final text = chapterTexts[i];
    buffer.write(text.length > 2000 ? text.substring(0, 2000) : text);
    buffer.write('\n');
    if (buffer.length >= _sampleLength) break;
  }

  return detectLanguage(buffer.toString());
}

/// Decides which language a book is read in.
///
/// The text wins over the metadata when the two disagree, because the
/// detector only answers when it is sure and metadata is wrong often. When
/// they agree the metadata is kept, since it may carry a region ("en-GB").
String? resolveBookLanguage(String? declared, List<String> chapterTexts) {
  final detected = detectBookLanguage(chapterTexts);
  final trimmed = declared?.trim();
  final declaredTag = trimmed == null || trimmed.isEmpty ? null : trimmed;

  if (detected == null) return declaredTag;
  if (declaredTag == null) return detected;

  final primary = declaredTag.split(RegExp('[-_]')).first.toLowerCase();
  return primary == detected ? declaredTag : detected;
}
