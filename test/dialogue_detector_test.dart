import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/services/dialogue_detector.dart';

List<String> _speech(String text, {String? language}) {
  return [
    for (final range in findDialogue(text, language: language))
      text.substring(range.start, range.end),
  ];
}

void main() {
  group('findDialogue - quotation marks', () {
    test('finds English curly quotes', () {
      expect(
        _speech('“Come here,” she said. “Now.”'),
        ['“Come here,”', '“Now.”'],
      );
    });

    test('finds straight quotes', () {
      expect(
        _speech('"Where are you going?" he asked.'),
        ['"Where are you going?"'],
      );
    });

    test('finds Romanian low-high quotes and guillemets', () {
      expect(
        _speech('El a zis: „Vino aici, te rog.” Apoi «Pleacă acum!» a strigat.'),
        ['„Vino aici, te rog.”', '«Pleacă acum!»'],
      );
    });

    test('a quote carries across sentences inside it', () {
      expect(
        _speech('“It is late. We should go,” she said.'),
        ['“It is late. We should go,”'],
      );
    });

    test('a short quoted phrase is not speech', () {
      expect(_speech('They called it “the Rock” for years.'), isEmpty);
      expect(_speech('Cartea „Ion” este un roman.'), isEmpty);
    });

    test('a short quote that ends like speech is speech', () {
      expect(_speech('“No!” she cried.'), ['“No!”']);
    });

    test('an unclosed curly quote runs to the end of the paragraph only', () {
      const text = '“This speech has no end\n\nThe next paragraph is narration.';

      expect(_speech(text), ['“This speech has no end']);
    });

    test('an unclosed straight quote is ignored', () {
      expect(_speech('He was 5\'10" tall and walked on.'), isEmpty);
    });
  });

  group('findDialogue - dialogue dashes', () {
    test('a line opening with a dash is speech', () {
      expect(_speech('— Bună ziua, domnule.'), ['— Bună ziua, domnule.']);
    });

    test('a spaced dash hands over to the narrator and back', () {
      expect(
        _speech('— Vino aici! — strigă el. — Plouă.'),
        ['— Vino aici!', ' — Plouă.'],
      );
    });

    test('each line is judged on its own', () {
      const text = '— Ce faci?\nEl nu răspunse.\n— Bine.';

      expect(_speech(text), ['— Ce faci?', '— Bine.']);
    });

    test('a plain hyphen opens speech only in a Romanian book', () {
      const text = '- Bună ziua, zise el.';

      expect(_speech(text, language: 'ro'), [text]);
      expect(_speech(text, language: 'en'), isEmpty);
      expect(_speech('-ul este un articol.', language: 'ro'), isEmpty);
    });

    test('a spaced hyphen hands over in a line opened by a hyphen', () {
      expect(
        _speech('- Unde te duci? - intreba bunica. - Afara ploua.', language: 'ro'),
        ['- Unde te duci?', ' - Afara ploua.'],
      );
    });

    test('speech wrapped over printed lines is kept together', () {
      // As a PDF delivers it: one spoken paragraph, three printed lines.
      const text = '- Ma duc la rau, bunico, sa vad daca a venit apa\n'
          'mare si daca s-a rupt podul.\n'
          'Bunica nu raspunse.';

      expect(_speech(text, language: 'ro'), [
        '- Ma duc la rau, bunico, sa vad daca a venit apa\n'
            'mare si daca s-a rupt podul.',
      ]);
    });

    test('a wrapped speech stops where the next one opens', () {
      const text = '— Vino aici\n— Nu vin.';

      expect(_speech(text), ['— Vino aici', '— Nu vin.']);
    });

    test('a hyphenated word inside a dash line does not end the speech', () {
      expect(
        _speech('— S-a dus într-o pădure.'),
        ['— S-a dus într-o pădure.'],
      );
    });
  });

  test('ranges are ordered and do not overlap', () {
    const text = '“One, two.” Then: — Trei, patru.\n— Cinci! — zise. — Șase.\n'
        '„Șapte, opt.”';
    final ranges = findDialogue(text, language: 'ro');

    for (var i = 1; i < ranges.length; i++) {
      expect(ranges[i].start, greaterThanOrEqualTo(ranges[i - 1].end));
    }
    for (final range in ranges) {
      expect(range.start, lessThan(range.end));
      expect(range.end, lessThanOrEqualTo(text.length));
    }
  });

  test('plain narration has no dialogue', () {
    expect(_speech('It was a dark night. Nothing moved.'), isEmpty);
    expect(_speech(''), isEmpty);
  });
}
