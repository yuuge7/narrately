import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/book.dart';
import 'package:narrately/models/chapter.dart';
import 'package:narrately/services/book_parser.dart';
import 'package:narrately/services/text_book_parser.dart';
import 'package:narrately/services/text_decoder.dart';

String _paragraph(String seed, int sentences) =>
    List.filled(sentences, seed).join(' ');

void main() {
  group('parseTextBook - plain text', () {
    test('splits on chapter headings in English', () {
      final text = [
        'Chapter 1',
        '',
        _paragraph('It was a dark and quiet night in the town.', 4),
        '',
        'Chapter 2: The Road',
        '',
        _paragraph('The road ran north out of the valley.', 4),
      ].join('\n');

      final book = parseTextBook(text, fileName: 'my_novel.txt');

      expect(book.title, 'my novel');
      expect(book.sections.map((s) => s.title),
          ['Chapter 1', 'Chapter 2: The Road']);
      expect(book.sections.first.text, startsWith('It was a dark'));
    });

    test('splits on chapter headings in Romanian', () {
      final text = [
        'Capitolul I',
        '',
        _paragraph('Era o noapte întunecată și liniștită în oraș.', 4),
        '',
        'Capitolul al doilea nu este un titlu, ci o propoziție obișnuită.',
        '',
        'Capitolul II',
        '',
        _paragraph('Drumul ducea spre nord, afară din vale.', 4),
        '',
        'Epilog',
        '',
        _paragraph('După mulți ani s-au întors acasă.', 4),
      ].join('\n');

      final book = parseTextBook(text, fileName: 'roman.txt');

      expect(book.sections.map((s) => s.title),
          ['Capitolul I', 'Capitolul II', 'Epilog']);
    });

    test('a body line that starts with a heading word is not a heading', () {
      final text = [
        'Chapter 1',
        '',
        'Part of the problem was that nobody had asked him.',
        'Part of him did not care.',
        '',
        'Chapter 2',
        '',
        'The end came quickly.',
      ].join('\n');

      final book = parseTextBook(text, fileName: 'book.txt');

      expect(book.sections, hasLength(2));
    });

    test('rejoins hard-wrapped paragraphs', () {
      final wrapped = [
        'This is the first line of a paragraph that was wrapped at a',
        'fixed width by whoever prepared the file, and it carries on',
        'here until the paragraph is finally finished.',
        '',
        'A second paragraph, also wrapped at about the same width as',
        'the first, follows after one blank line.',
      ].join('\n');

      expect(
        unwrapParagraphs(wrapped),
        'This is the first line of a paragraph that was wrapped at a fixed '
        'width by whoever prepared the file, and it carries on here until the '
        'paragraph is finally finished.\n\n'
        'A second paragraph, also wrapped at about the same width as the '
        'first, follows after one blank line.',
      );
    });

    test('treats long lines as one paragraph each', () {
      final first = _paragraph('A long line that is one whole paragraph.', 5);
      final second = _paragraph('Another paragraph on a single line.', 5);

      expect(unwrapParagraphs('$first\n$second'), '$first\n\n$second');
    });

    test('cuts a file with no headings into parts', () {
      final paragraph = _paragraph('Words fill the page without a heading.', 30);
      final text = List.filled(40, paragraph).join('\n\n');

      final english = parseTextBook(text, fileName: 'long.txt');
      expect(english.sections.length, greaterThan(1));
      expect(english.sections.first.title, 'Part 1');

      final words = english.sections
          .map((s) => s.text.split(RegExp(r'\s+')).length)
          .reduce((a, b) => a + b);
      expect(words, text.split(RegExp(r'\s+')).length);
    });

    test('names the parts in Romanian for a Romanian text', () {
      final paragraph = _paragraph(
        'Era un împărat care avea trei feciori și nu știa ce să facă.',
        25,
      );
      final text = List.filled(40, paragraph).join('\n\n');

      final book = parseTextBook(text, fileName: 'poveste.txt');
      expect(book.sections.first.title, 'Partea 1');
    });

    test('a short file with no headings is one chapter named after the book', () {
      final book = parseTextBook('Just a short note.', fileName: 'note.txt');

      expect(book.sections, hasLength(1));
      expect(book.sections.single.title, 'note');
    });

    test('reads the Project Gutenberg header and drops the licence', () {
      final text = [
        'The Project Gutenberg eBook of Example',
        '',
        'Title: An Example Book',
        'Author: Jane Writer',
        'Language: English',
        '',
        '*** START OF THE PROJECT GUTENBERG EBOOK AN EXAMPLE BOOK ***',
        '',
        'CHAPTER I',
        '',
        _paragraph('The story begins on a cold morning.', 4),
        '',
        'CHAPTER II',
        '',
        _paragraph('The story goes on into the afternoon.', 4),
        '',
        '*** END OF THE PROJECT GUTENBERG EBOOK AN EXAMPLE BOOK ***',
        '',
        'Updated editions will replace the previous one.',
      ].join('\n');

      final book = parseTextBook(text, fileName: 'pg1234.txt');

      expect(book.title, 'An Example Book');
      expect(book.author, 'Jane Writer');
      expect(book.language, 'en');
      expect(book.sections.map((s) => s.title), ['CHAPTER I', 'CHAPTER II']);
      expect(book.sections.last.text, isNot(contains('Updated editions')));
    });

    test('drops a copyright page', () {
      final text = [
        'Copyright',
        '',
        'All rights reserved. ISBN 978-0-00-000000-0.',
        '',
        'Chapter 1',
        '',
        _paragraph('The story begins.', 5),
        '',
        'Chapter 2',
        '',
        _paragraph('The story ends.', 5),
      ].join('\n');

      final book = parseTextBook(text, fileName: 'book.txt');

      expect(book.sections.map((s) => s.title), ['Chapter 1', 'Chapter 2']);
    });
  });

  group('parseTextBook - Markdown', () {
    test('uses headings as chapters and strips the markup', () {
      const text = '''
# My Book

## First

Some **bold** and *italic* text with a [link](https://example.com).

![cover](cover.png)

## Second

- A list item
> A quotation

```
code that should not be read
```
''';

      final book = parseTextBook(text, fileName: 'book.md');

      expect(book.title, 'My Book');
      expect(book.sections.map((s) => s.title), ['First', 'Second']);
      expect(book.sections.first.text,
          'Some bold and italic text with a link.');
      expect(book.sections.last.text, 'A list item\n\nA quotation');
    });
  });

  group('parseTextBook - HTML', () {
    test('takes the title from the document and chapters from headings', () {
      const html = '''
<html><head><title>Povestea mea</title><style>p { color: red; }</style></head>
<body>
<h1>Capitolul 1</h1>
<p>Era odat&#259; un &#238;mp&#259;rat.</p>
<h1>Capitolul 2</h1>
<p>A plecat &icirc;n lume.</p>
</body></html>''';

      final book = parseTextBook(html, fileName: 'poveste.html');

      expect(book.title, 'Povestea mea');
      expect(book.sections.map((s) => s.title), ['Capitolul 1', 'Capitolul 2']);
      expect(book.sections.first.text, 'Era odată un împărat.');
    });
  });

  group('decodeText', () {
    test('reads UTF-8 with and without a byte-order mark', () {
      final bytes = Uint8List.fromList(utf8.encode('și țară'));
      expect(decodeText(bytes), 'și țară');

      final withBom = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...bytes]);
      expect(decodeText(withBom), 'și țară');
    });

    test('reads Romanian saved as Windows-1250', () {
      // "şi ţară în" — ş=BA, ţ=FE, ă=E3, î=EE
      final bytes = Uint8List.fromList([
        0xBA, 0x69, 0x20, 0xFE, 0x61, 0x72, 0xE3, 0x20, 0xEE, 0x6E,
      ]);

      expect(decodeText(bytes), 'şi ţară în');
    });

    test('reads Western European text as Windows-1252', () {
      // "café “déjà”" — é=E9, à=E0, quotes=93/94
      final bytes = Uint8List.fromList([
        0x63, 0x61, 0x66, 0xE9, 0x20, 0x93, 0x64, 0xE9, 0x6A, 0xE0, 0x94,
      ]);

      expect(decodeText(bytes), 'café “déjà”');
    });

    test('reads UTF-16 with a byte-order mark', () {
      final little = Uint8List.fromList([0xFF, 0xFE, 0x19, 0x02, 0x69, 0x00]);
      final big = Uint8List.fromList([0xFE, 0xFF, 0x02, 0x19, 0x00, 0x69]);

      expect(decodeText(little), 'și');
      expect(decodeText(big), 'și');
    });
  });

  group('withResolvedLanguage', () {
    Book book(String? language, String text) {
      return Book(
        id: 'b',
        title: 'Poveşti',
        author: 'Autor',
        filePath: '/x.txt',
        language: language,
        chapters: [
          Chapter(
            id: 'c',
            bookId: 'b',
            index: 0,
            title: 'Începutul poveştii',
            textContent: text,
            wordCount: text.split(' ').length,
          ),
        ],
      );
    }

    const romanian =
        'A fost odată ca niciodată un împărat care avea trei feciori şi nu '
        'ştia pe care dintre ei să-l lase moştenitor, pentru că toţi erau '
        'foarte buni şi viteji, iar el nu voia să facă nimic greşit când va '
        'trebui să aleagă între ei după atâta vreme.';

    test('sets the language of a book that has none and repairs its text', () {
      final resolved = withResolvedLanguage(book(null, romanian));

      expect(resolved.language, 'ro');
      expect(resolved.title, 'Povești');
      expect(resolved.chapters.single.title, 'Începutul poveștii');
      expect(resolved.chapters.single.textContent, isNot(contains('ş')));
      expect(resolved.chapters.single.textContent.length, romanian.length);
    });

    test('overrides metadata that calls a Romanian book English', () {
      expect(withResolvedLanguage(book('en', romanian)).language, 'ro');
    });

    test('leaves a book alone when nothing can be decided', () {
      final unchanged = withResolvedLanguage(book(null, 'Too short.'));

      expect(unchanged.language, isNull);
      expect(unchanged.title, 'Poveşti');
    });
  });

  test('isBookFile recognises every importable extension', () {
    for (final name in [
      'a.epub', 'a.PDF', 'a.txt', 'a.md', 'a.markdown', 'a.html', 'a.htm',
    ]) {
      expect(isBookFile('/books/$name'), isTrue, reason: name);
    }
    expect(isBookFile('/books/a.jpg'), isFalse);
    expect(isBookFile('/books/README'), isFalse);
  });
}
