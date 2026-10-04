import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/pronunciation.dart';
import 'package:narrately/services/dialogue_detector.dart';
import 'package:narrately/services/speech_text.dart';
import 'package:narrately/services/text_chunker.dart';

const _all = SpeechOptions(
  skipFootnotes: true,
  skipUrls: true,
  expandAbbreviations: true,
  romanNumerals: true,
);

SpeechOptions _options(String? language, {List<Pronunciation>? words}) {
  return SpeechOptions(
    language: language,
    skipFootnotes: true,
    skipUrls: true,
    expandAbbreviations: true,
    romanNumerals: true,
    pronunciations: words ?? const [],
  );
}

String _spoken(String source, String? language) =>
    toSpokenText(source, _options(language)).text;

Pronunciation _word(
  String pattern,
  String replacement, {
  String? language,
  bool caseSensitive = false,
}) {
  return Pronunciation(
    id: pattern,
    pattern: pattern,
    replacement: replacement,
    language: language,
    caseSensitive: caseSensitive,
  );
}

void main() {
  group('applyEdits', () {
    test('no edits leaves the text and offsets alone', () {
      final spoken = applyEdits('plain text', const []);

      expect(spoken.text, 'plain text');
      expect(spoken.map.toSource(6, 10), (6, 10));
    });

    test('maps a word after a longer replacement back to its source', () {
      // "dl. Pop" -> "domnul Pop"
      final spoken = applyEdits('dl. Pop', const [SpeechEdit(0, 3, 'domnul')]);

      expect(spoken.text, 'domnul Pop');
      expect(spoken.map.toSource(7, 10), (4, 7));
    });

    test('a word inside a replacement maps to everything it replaced', () {
      final spoken = applyEdits('dl. Pop', const [SpeechEdit(0, 3, 'domnul')]);

      expect(spoken.map.toSource(0, 6), (0, 3));
      expect(spoken.map.toSource(2, 4), (0, 3));
    });

    test('maps across a deletion', () {
      // "one[12] two" -> "one two"
      final spoken = applyEdits('one[12] two', const [SpeechEdit(3, 7, '')]);

      expect(spoken.text, 'one two');
      expect(spoken.map.toSource(0, 3), (0, 3));
      expect(spoken.map.toSource(4, 7), (8, 11));
    });

    test('drops an edit that overlaps an earlier one', () {
      final spoken = applyEdits('abcdef', const [
        SpeechEdit(1, 4, 'X'),
        SpeechEdit(3, 5, 'Y'),
      ]);

      expect(spoken.text, 'aXef');
    });
  });

  group('footnotes and links', () {
    test('removes bracketed and superscript markers', () {
      expect(_spoken('A claim[12] and another.³ Next.', 'en'),
          'A claim and another. Next.');
    });

    test('removes a number glued to the end of a sentence', () {
      expect(_spoken('It changed history.12 The next day', 'en'),
          'It changed history. The next day');
    });

    test('keeps units and Romanian references that look like markers', () {
      expect(_spoken('O cameră de 20 m² la pag.47 din carte.', 'ro'),
          contains('m²'));
      expect(_spoken('Vezi alin.2 pentru detalii.', 'ro'), contains('2'));
    });

    test('removes a web address', () {
      expect(_spoken('See https://example.com/a?b=1 for more.', 'en'),
          'See  for more.');
      expect(_spoken('Vezi www.exemplu.ro acum.', 'ro'), 'Vezi  acum.');
    });

    test('leaves everything alone when the options are off', () {
      const text = 'A claim[12] at https://example.com.';
      expect(toSpokenText(text, const SpeechOptions()).text, text);
    });
  });

  group('abbreviations - Romanian', () {
    test('expands forms of address', () {
      expect(_spoken('Dl. Popescu și dna. Ionescu au sosit.', 'ro'),
          'domnul Popescu și doamna Ionescu au sosit.');
    });

    test('expands the hyphenated forms without a full stop', () {
      expect(_spoken('D-l Goe și d-na Mița.', 'ro'), 'domnul Goe și doamna Mița.');
    });

    test('expands reference abbreviations only before a number', () {
      expect(_spoken('Vezi nr. 5 și pag. 47.', 'ro'),
          'Vezi numărul 5 și pagina 47.');
      expect(_spoken('La art. 12 alin. 3.', 'ro'),
          'La articolul 12 alineatul 3.');
    });

    test('keeps the sentence break after a closing abbreviation', () {
      expect(_spoken('Mere, pere etc. Apoi a plecat.', 'ro'),
          'Mere, pere et cetera. Apoi a plecat.');
      expect(_spoken('Mere, pere etc., toate bune.', 'ro'),
          'Mere, pere et cetera, toate bune.');
    });

    test('expands dates and the longest match first', () {
      expect(_spoken('În anul 44 î.Hr. Cezar a murit.', 'ro'),
          'În anul 44 înainte de Hristos. Cezar a murit.');
      expect(_spoken('Cărți, caiete ș.a.m.d. erau acolo.', 'ro'),
          'Cărți, caiete și așa mai departe erau acolo.');
    });

    test('matches text typeset with cedilla letters', () {
      expect(_spoken('Cărţi, caiete ş.a.m.d. erau acolo.', 'ro'),
          'Cărți, caiete și așa mai departe erau acolo.');
    });

    test('is not applied to an English book', () {
      expect(_spoken('The dl. file and str. type.', 'en'),
          'The dl. file and str. type.');
    });
  });

  group('abbreviations - English', () {
    test('expands scholarly shorthand', () {
      expect(_spoken('Fruit, e.g. apples, i.e. the red ones.', 'en'),
          'Fruit, for example apples, that is the red ones.');
      expect(_spoken('Smith et al. found it.', 'en'),
          'Smith and others found it.');
    });

    test('keeps the full stop when a closing abbreviation ends a sentence', () {
      expect(_spoken('Apples, pears etc. Then he left.', 'en'),
          'Apples, pears et cetera. Then he left.');
    });

    test('expands number abbreviations only before a number', () {
      expect(_spoken('See p. 47 and vol. 2.', 'en'), 'See page 47 and volume 2.');
      expect(_spoken('See vol. IV for more.', 'en'), 'See volume 4 for more.');
    });

    test('does not mistake a sentence ending in "no." for "number"', () {
      expect(_spoken('He said no. I left.', 'en'), 'He said no. I left.');
      expect(_spoken('He said no. 5 was free.', 'en'), 'He said number 5 was free.');
    });

    test('does nothing when the language is unknown', () {
      expect(_spoken('Fruit, e.g. apples.', null), 'Fruit, e.g. apples.');
    });
  });

  group('Roman numerals', () {
    test('converts a numeral after a heading keyword', () {
      expect(_spoken('Chapter IV', 'en'), 'Chapter 4');
      expect(_spoken('Capitolul XII', 'ro'), 'Capitolul 12');
      expect(_spoken('În secolul XIX s-a schimbat.', 'ro'),
          'În secolul 19 s-a schimbat.');
    });

    test('converts Romanian ordinals', () {
      expect(_spoken('Ludovic al XIV-lea și a II-a soție.', 'ro'),
          'Ludovic al 14-lea și a 2-a soție.');
    });

    test('converts a numeral alone on its line', () {
      expect(_spoken('VII', 'en'), '7');
      expect(_spoken('III.', 'ro'), '3.');
    });

    test('leaves the pronoun I alone', () {
      expect(_spoken('The book I read was long.', 'en'),
          'The book I read was long.');
      expect(_spoken('In part I agree.', 'en'), 'In part I agree.');
    });

    test('still reads a heading that is numbered I', () {
      expect(_spoken('Book I', 'en'), 'Book 1');
      expect(_spoken('Partea I', 'ro'), 'Partea 1');
    });

    test('leaves single-letter labels and ordinary words alone', () {
      expect(_spoken('See Part C and Section D.', 'en'),
          'See Part C and Section D.');
      expect(_spoken('MIX', 'en'), 'MIX');
      expect(_spoken('part vi of the mix', 'en'), 'part vi of the mix');
    });

    test('romanToInt rejects malformed numerals', () {
      expect(romanToInt('XIV'), 14);
      expect(romanToInt('MCMXCIV'), 1994);
      expect(romanToInt('IIII'), isNull);
      expect(romanToInt('VX'), isNull);
      expect(romanToInt(''), isNull);
    });
  });

  group('pronunciations', () {
    test('replaces a whole word, ignoring case', () {
      final options = _options('en', words: [_word('Hermione', 'Her-my-oh-nee')]);

      expect(toSpokenText('hermione and Hermione left.', options).text,
          'Her-my-oh-nee and Her-my-oh-nee left.');
    });

    test('does not match inside a longer word', () {
      final options = _options('en', words: [_word('art', 'aaart')]);

      expect(toSpokenText('The artist made art.', options).text,
          'The artist made aaart.');
    });

    test('treats Romanian letters as part of the word', () {
      final options = _options('ro', words: [_word('ara', 'X')]);

      // \b would see a boundary before "ara" in "țara".
      expect(toSpokenText('Țara și ara.', options).text, 'Țara și X.');
    });

    test('respects case when asked to', () {
      final options = _options(
        'en',
        words: [_word('US', 'you ess', caseSensitive: true)],
      );

      expect(toSpokenText('Tell us about the US.', options).text,
          'Tell us about the you ess.');
    });

    test('is limited to its language', () {
      final words = [_word('Goethe', 'Ghiote', language: 'ro')];

      expect(toSpokenText('Goethe a scris.', _options('ro', words: words)).text,
          'Ghiote a scris.');
      expect(toSpokenText('Goethe wrote.', _options('en', words: words)).text,
          'Goethe wrote.');
    });

    test('matches either spelling of ș and ț', () {
      final words = [_word('Ştefan', 'Shtefan')];

      expect(toSpokenText('Ștefan cel Mare.', _options('ro', words: words)).text,
          'Shtefan cel Mare.');
    });

    test('wins over a built-in abbreviation', () {
      final words = [_word('etc', 'și restul')];

      expect(
        toSpokenText('Mere, pere etc, toate.', _options('ro', words: words)).text,
        'Mere, pere și restul, toate.',
      );
    });
  });

  group('line breaks', () {
    test('rejoins a word split across lines', () {
      expect(_spoken('It was impor-\ntant to him.', 'en'),
          'It was important to him.');
    });

    test('keeps the hyphen of a real Romanian compound', () {
      expect(_spoken('El s-\na dus într-\no pădure.', 'ro'),
          'El s-a dus într-o pădure.');
      expect(_spoken('Era impor-\ntant pentru el.', 'ro'),
          'Era important pentru el.');
    });

    test('reads a soft line break as a space', () {
      expect(_spoken('the cat sat on the\nmat and purred', 'en'),
          'the cat sat on the mat and purred');
    });
  });

  group('page furniture', () {
    test('finds lines repeated across a chapter', () {
      final text = [
        'DUNE | 46',
        'The first page of text runs on here for the width of a line',
        'and then carries on to a second line of about the same width',
        'DUNE | 47',
        'The second page of text runs on here for the width of a line',
        'and it too carries on to another line of much the same width',
        'DUNE | 48',
        'The third page of text is here, as wide as the ones before it',
        'and that is all.',
      ].join('\n');

      expect(findRepeatedLines(text), {'dune | #'});
    });

    test('a repeated line as wide as the body text is not a header', () {
      // Losing a line of the book is worse than reading a header aloud.
      const body = 'a line from the middle of a paragraph that happens to recur';
      final text = [
        for (var page = 1; page <= 4; page++) ...[
          'The page begins with a line of ordinary width, number $page here',
          body,
          'and the page ends with another line of ordinary width as well.',
        ],
      ].join('\n');

      expect(findRepeatedLines(text), isEmpty);
    });

    test('does not count a repeated line that ends a clause', () {
      final text = List.filled(4, 'Nevermore.').join('\nSome other line of verse\n');

      expect(findRepeatedLines(text), isNot(contains('nevermore.')));
    });

    test('drops page numbers and running headers from the speech', () {
      const options = SpeechOptions(
        skipPageFurniture: true,
        repeatedLines: {'dune | #'},
      );

      expect(
        toSpokenText('the cat sat on the\n47\nDUNE | 47\nmat and purred', options)
            .text,
        'the cat sat on the mat and purred',
      );
      expect(toSpokenText('Pagina 12 din 300', options).text.trim(), isEmpty);
    });

    test('leaves a bare number alone when the option is off', () {
      expect(toSpokenText('12', _all).text, '12');
    });
  });

  group('buildSpeech', () {
    test('one segment per chunk when there is no dialogue', () {
      const chunk = TextChunk('A plain sentence.', 40);
      final segments = buildSpeech(chunk, const SpeechOptions());

      expect(segments, hasLength(1));
      expect(segments.single.text, 'A plain sentence.');
      expect(segments.single.isDialogue, isFalse);
    });

    test('a chunk with nothing to say produces no segments', () {
      expect(buildSpeech(const TextChunk('* * *', 0), const SpeechOptions()),
          isEmpty);
      expect(buildSpeech(const TextChunk('———', 0), const SpeechOptions()),
          isEmpty);
    });

    test('splits speech from narration', () {
      const text = '“Come here,” she said.';
      final segments = buildSpeech(
        const TextChunk(text, 100),
        const SpeechOptions(),
        // The chunk starts at offset 100 of its chapter; the quotation is its
        // first twelve characters.
        dialogue: const [DialogueRange(100, 112)],
      );

      expect(segments.map((s) => s.text), ['“Come here,”', ' she said.']);
      expect(segments.map((s) => s.isDialogue), [true, false]);
    });

    test('word offsets come back in terms of the displayed chunk', () {
      const text = 'Dl. Pop a zis: „Vino!”';
      final segments = buildSpeech(
        const TextChunk(text, 0),
        _options('ro'),
        dialogue: const [DialogueRange(15, 22)],
      );

      // Narration: "domnul Pop a zis: " — "Pop" is at 7..10 in the speech and
      // 4..7 on screen.
      expect(segments.first.text, startsWith('domnul Pop'));
      expect(segments.first.toChunkRange(7, 10), (4, 7));
      // "domnul" itself highlights the whole of "Dl.".
      expect(segments.first.toChunkRange(0, 6), (0, 3));

      // Dialogue: offsets are relative to the segment, so they are shifted by
      // where the segment starts in the chunk.
      final speech = segments.last;
      expect(speech.isDialogue, isTrue);
      final (start, end) = speech.toChunkRange(1, 5);
      expect(text.substring(start, end), 'Vino');
    });
  });
}
