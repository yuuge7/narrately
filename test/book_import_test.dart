import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/models/book.dart';
import 'package:narrately/models/chapter.dart';
import 'package:narrately/services/book_parse_exception.dart';
import 'package:narrately/services/book_search.dart';
import 'package:narrately/services/epub_parser_service.dart';
import 'package:narrately/services/pdf_parser_service.dart';
import 'package:narrately/services/text_book_parser.dart';
import 'package:narrately/services/text_chunker.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

String page(String title, String body) =>
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>$title</title>'
    '</head><body>$body</body></html>';

String words(int count, String word) => List.filled(count, word).join(' ');

void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('narrately_test'));
  tearDown(() => folder.deleteSync(recursive: true));

  /// An EPUB 3 of two chapters whose manifest declares its contents as
  /// [contents], with an EPUB 2 table of contents too when [ncx] is set.
  Future<Book> importEpub({
    required String contents,
    bool ncx = false,
    bool spineToc = false,
    String version = 'version="3.0"',
    String? body,
    String first = 'one.xhtml',
    bool encode = true,
    String nav = '<li><a href="one.xhtml">One</a></li>'
        '<li><a href="two.xhtml">Two</a></li>',
  }) {
    final archive = Archive();
    final firstLink =
        encode ? Uri.encodeFull(first) : first.replaceAll('&', '&amp;');
    void add(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('mimetype', 'application/epub+zip');
    add('META-INF/container.xml', '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''');
    add('OEBPS/content.opf', '''<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" $version unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="id">x</dc:identifier><dc:title> Cărți </dc:title><dc:language>en</dc:language>
<meta property="dcterms:modified">2020-01-01T00:00:00Z</meta>
</metadata>
<manifest>
$contents
${ncx ? '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>' : ''}
<item id="one" href="$firstLink" media-type="application/xhtml+xml"/>
<item id="two" href="two.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine${ncx || spineToc ? ' toc="ncx"' : ''}><itemref idref="one"/><itemref idref="two"/></spine>
</package>''');
    add(
      'OEBPS/nav.xhtml',
      page(
        'Contents',
        '<nav><ol>$nav</ol></nav>',
      ),
    );
    add('OEBPS/toc.ncx', '''<?xml version="1.0"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><head/>
<docTitle><text>T</text></docTitle><navMap>
<navPoint id="a" playOrder="1"><navLabel><text>One</text></navLabel><content src="$firstLink"/></navPoint>
<navPoint id="b" playOrder="2"><navLabel><text>Two</text></navLabel><content src="two.xhtml"/></navPoint>
</navMap></ncx>''');
    add('OEBPS/cover.xhtml', page('Cover', '<p>Cover</p>'));
    add('OEBPS/$first', page('One', body ?? '<p>${words(600, 'one')}</p>'));
    add('OEBPS/two.xhtml', page('Two', body ?? '<p>${words(600, 'two')}</p>'));

    final file = File('${folder.path}/book.epub')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    return EpubParserService().parseEpub(file.path, folder.path);
  }

  const nav = 'id="contents" href="nav.xhtml" media-type="application/xhtml+xml"';

  group('EPUB contents', () {
    test('declared the usual way', () async {
      final book = await importEpub(contents: '<item $nav properties="nav"/>');
      expect(book.chapters.map((c) => c.title), ['One', 'Two']);
      expect(book.title, 'Cărți');
    });

    test('declared along with other properties', () async {
      final book =
          await importEpub(contents: '<item $nav properties="nav scripted"/>');
      expect(book.chapters, hasLength(2));
    });

    test('in single quotes, with a closing tag', () async {
      final book = await importEpub(
        contents: "<item properties='scripted nav' "
            "${nav.replaceAll('"', "'")}></item>",
        version: "version='3.0'",
      );
      expect(book.chapters, hasLength(2));
    });

    test('undeclared, recognised by name', () async {
      final book = await importEpub(contents: '<item $nav/>');
      expect(book.chapters, hasLength(2));
    });

    test('undeclared, with EPUB 2 contents that are missing', () async {
      final book = await importEpub(contents: '<item $nav/>', spineToc: true);
      expect(book.chapters, hasLength(2));
    });

    test('undeclared, with the EPUB 2 contents alongside', () async {
      final book = await importEpub(contents: '', ncx: true);
      expect(book.chapters.map((c) => c.title), ['One', 'Two']);
    });

    test('declared but broken, with the EPUB 2 contents alongside', () async {
      final book = await importEpub(
        // Marked as the contents, but there is no list of chapters in it.
        contents: '<item id="contents" href="cover.xhtml" '
            'media-type="application/xhtml+xml" properties="nav"/>',
        ncx: true,
      );
      expect(book.chapters, hasLength(2));
    });
  });

  group('EPUB faults that used to cost the whole book', () {
    const declared = '<item $nav properties="nav"/>';

    test('file names with spaces and diacritics', () async {
      final book = await importEpub(
        contents: declared,
        first: 'partea întâi.xhtml',
        nav: '<li><a href="${Uri.encodeFull('partea întâi.xhtml')}">Unu</a>'
            '</li><li><a href="two.xhtml">Two</a></li>',
      );
      expect(book.chapters.map((c) => c.title), ['Unu', 'Two']);
      expect(book.chapters.first.textContent, startsWith('one'));
    });

    test('the same, not percent-encoded, with an EPUB 2 contents', () async {
      final book = await importEpub(
        contents: '',
        ncx: true,
        version: 'version="2.0"',
        first: 'întâi & așa.xhtml',
        encode: false,
      );
      expect(book.chapters.map((c) => c.title), ['One', 'Two']);
    });

    test('a contents entry that leads nowhere', () async {
      final book = await importEpub(
        contents: declared,
        nav: '<li><a href="gone.xhtml">Gone</a></li>',
      );
      expect(book.chapters, hasLength(2));
    });

    test('a listed picture that is not there', () async {
      final book = await importEpub(
        contents: '$declared<item id="pic" href="gone.png" '
            'media-type="image/png" properties="cover-image"></item>',
      );
      expect(book.chapters, hasLength(2));
    });

    test('no table of contents at all', () async {
      final book = await importEpub(contents: '');
      expect(book.chapters, hasLength(2));
    });
  });

  test('chapters under a part that is not a link keep their titles', () async {
    final book = await importEpub(
      contents: '<item $nav properties="nav"/>',
      nav: '<li><span>Part I</span><ol><li><a href="one.xhtml">One</a></li>'
          '<li><a href="two.xhtml">Two</a></li></ol></li>',
    );
    expect(book.chapters.map((c) => c.title), ['One', 'Two']);
  });

  test('an EPUB of images is turned away, in one plain sentence', () async {
    await expectLater(
      importEpub(
        contents: '<item $nav properties="nav"/>',
        body: '<img src="scan.jpg"/>',
      ),
      throwsA(isA<BookParseException>().having(
        (e) => e.message,
        'message',
        startsWith('This EPUB has no text to read aloud.'),
      )),
    );
  });

  group('extractPlainText', () {
    String text(String html) => EpubParserService.extractPlainText(html);

    test('decodes named letters', () {
      expect(text('&Icirc;n s&acirc;n, caf&eacute; &copy; &abreve;&scedil;'),
          'În sân, café © ăş');
      expect(text('&nosuch; &AMPLE; a & b;'), '&nosuch; &AMPLE; a & b;');
      expect(text('&amp;eacute; &amp;amp;'), '&eacute; &amp;');
    });

    test('keeps table cells and list terms apart', () {
      expect(text('<table><tr><td>One</td><td>Two</td></tr>'
          '<tr><td>Three</td></tr></table>'), 'One Two\n\nThree');
      expect(text('<dl><dt>Term</dt><dd>Meaning</dd></dl>'), 'Term\n\nMeaning');
      expect(text('<section>A</section><section>B</section>'), 'A\n\nB');
    });
  });

  group('PDF', () {
    Future<Book> importPdf(void Function(PdfDocument) build) async {
      final document = PdfDocument();
      build(document);
      final file = File('${folder.path}/book.pdf')
        ..writeAsBytesSync(await document.save());
      document.dispose();
      return PdfParserService().parsePdf(file.path);
    }

    PdfPage write(PdfDocument document, String text) {
      final page = document.pages.add();
      page.graphics.drawString(
        text,
        PdfStandardFont(PdfFontFamily.helvetica, 8),
        bounds: const Rect.fromLTWH(0, 0, 500, 700),
      );
      return page;
    }

    test('keeps the text before the first bookmark', () async {
      final book = await importPdf((document) {
        write(document, words(400, 'before'));
        final second = write(document, words(50, 'after'));
        document.bookmarks.add('Appendix').destination = PdfDestination(second);
      });
      expect(book.chapters.map((c) => c.title), ['Page 1', 'Appendix']);
      expect(book.chapters.first.textContent, contains('before'));
      expect(book.chapters.map((c) => c.index), [0, 1]);
    });

    test('separates words that are only placed apart', () async {
      // The way LaTeX writes a line: one string a word, and a distance to
      // move in between.
      String line(String text, int y) =>
          'BT /F1 10 Tf 50 $y Td '
          '[${text.split(' ').map((w) => '($w)').join(' -333 ')}] TJ ET\n';
      final content = line('Recurrent neural networks have been firmly', 700) +
          line('established as state of the art approaches.', 688) +
          line('A second paragraph begins further down here.', 660);
      final objects = [
        '<</Type/Catalog/Pages 2 0 R>>',
        '<</Type/Pages/Kids[3 0 R]/Count 1>>',
        '<</Type/Page/Parent 2 0 R/MediaBox[0 0 600 800]/Contents 4 0 R'
            '/Resources<</Font<</F1 5 0 R>>>>>>',
        '<</Length ${content.length}>>\nstream\n${content}endstream',
        '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>',
      ];
      final pdf = StringBuffer('%PDF-1.4\n');
      final offsets = <int>[];
      for (final (i, object) in objects.indexed) {
        offsets.add(pdf.length);
        pdf.write('${i + 1} 0 obj\n$object\nendobj\n');
      }
      final xref = pdf.length;
      pdf.write('xref\n0 6\n0000000000 65535 f \n');
      for (final offset in offsets) {
        pdf.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
      }
      pdf.write('trailer\n<</Size 6/Root 1 0 R>>\nstartxref\n$xref\n%%EOF');

      final file = File('${folder.path}/latex.pdf')
        ..writeAsStringSync(pdf.toString());
      final book = await PdfParserService().parsePdf(file.path);
      expect(
        book.chapters.single.textContent,
        'Recurrent neural networks have been firmly\n'
        'established as state of the art approaches.\n\n'
        'A second paragraph begins further down here.',
      );
    });

    test('leaves out a short title page before the first bookmark', () async {
      final book = await importPdf((document) {
        write(document, 'A Title');
        final second = write(document, words(50, 'after'));
        document.bookmarks.add('One').destination = PdfDestination(second);
      });
      expect(book.chapters.map((c) => c.title), ['One']);
    });

    test('without text is turned away', () async {
      await expectLater(
        importPdf((document) => document.pages.add()),
        throwsA(isA<BookParseException>().having(
          (e) => e.message,
          'message',
          startsWith('This PDF has no text to read aloud.'),
        )),
      );
    });
  });

  group('text files', () {
    test('a stray control character does not break the import', () {
      final parsed = parseTextBook(
        '\u0001\nHello\u0000 there.\n\u0001x\n',
        fileName: 'a.txt',
      );
      expect(parsed.sections.single.text, contains('Hello there.'));
    });

    test('underscores inside a name are left alone', () {
      final parsed = parseTextBook(
        'Set snake_case_name and _this one_ and __that__.',
        fileName: 'a.md',
      );
      expect(
        parsed.sections.single.text,
        'Set snake_case_name and this one and that.',
      );
    });
  });

  test('search offsets hold after a letter that grows in lower case', () {
    const text = 'İİİİ then the needle at the end needle';
    const found = Book(
      id: 'b',
      title: 'B',
      author: 'A',
      filePath: 'b',
      chapters: [
        Chapter(
          id: 'c',
          bookId: 'b',
          index: 0,
          title: 'C',
          textContent: text,
          wordCount: 8,
        ),
      ],
    );
    for (final match in searchBook(found, 'Needle')) {
      expect(text.substring(match.offset, match.offset + 6), 'needle');
    }
    expect(searchBook(found, 'Needle'), hasLength(2));
  });

  test('a hard cut does not split an emoji', () {
    final chunks = chunkWithOffsets('a${'😀' * 3000}');
    expect(chunks.length, greaterThan(1));
    for (final chunk in chunks) {
      expect(chunk.text.codeUnitAt(0) & 0xFC00, isNot(0xDC00));
    }
  });
}
