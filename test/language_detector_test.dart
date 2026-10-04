import 'package:flutter_test/flutter_test.dart';
import 'package:narrately/services/language_detector.dart';
import 'package:narrately/services/romanian_text.dart';

const _english =
    'It was the best of times, it was the worst of times, it was the age of '
    'wisdom, it was the age of foolishness, it was the epoch of belief, it '
    'was the epoch of incredulity, it was the season of Light, it was the '
    'season of Darkness, it was the spring of hope, it was the winter of '
    'despair, we had everything before us, we had nothing before us.';

const _romanian =
    'A fost odată ca niciodată, că de n-ar fi, nu s-ar povesti. Era un împărat '
    'care avea trei feciori și nu știa pe care dintre ei să-l lase moștenitor. '
    'Într-o zi i-a chemat pe toți și le-a spus că acela care va aduce cel mai '
    'frumos dar pentru împărăție va primi coroana după moartea lui.';

const _romanianNoDiacritics =
    'A fost odata ca niciodata, ca de n-ar fi, nu s-ar povesti. Era un imparat '
    'care avea trei feciori si nu stia pe care dintre ei sa-l lase mostenitor. '
    'Intr-o zi i-a chemat pe toti si le-a spus ca acela care va aduce cel mai '
    'frumos dar pentru imparatie va primi coroana dupa moartea lui.';

const _french =
    'Longtemps, je me suis couché de bonne heure. Parfois, à peine ma bougie '
    'éteinte, mes yeux se fermaient si vite que je n’avais pas le temps de me '
    'dire: Je m’endors. Et, une demi-heure après, la pensée qu’il était temps '
    'de chercher le sommeil m’éveillait; je voulais poser le volume que je '
    'croyais avoir encore dans les mains et souffler ma lumière.';

const _german =
    'Als Gregor Samsa eines Morgens aus unruhigen Träumen erwachte, fand er '
    'sich in seinem Bett zu einem ungeheueren Ungeziefer verwandelt. Er lag '
    'auf seinem panzerartig harten Rücken und sah, wenn er den Kopf ein wenig '
    'hob, seinen gewölbten, braunen, von bogenförmigen Versteifungen '
    'geteilten Bauch, auf dessen Höhe sich die Bettdecke kaum noch erhalten '
    'konnte.';

void main() {
  group('detectLanguage', () {
    test('recognises English', () {
      expect(detectLanguage(_english), 'en');
    });

    test('recognises Romanian', () {
      expect(detectLanguage(_romanian), 'ro');
    });

    test('recognises Romanian typed without diacritics', () {
      expect(detectLanguage(_romanianNoDiacritics), 'ro');
    });

    test('recognises Romanian with cedilla letters', () {
      final cedilla = _romanian.replaceAll('ș', 'ş').replaceAll('ț', 'ţ');
      expect(detectLanguage(cedilla), 'ro');
    });

    test('recognises Romanian that was decoded with the wrong code page', () {
      final mangled = _romanian
          .replaceAll('ă', 'ã')
          .replaceAll('ș', 'º')
          .replaceAll('ț', 'þ');
      expect(detectLanguage(mangled), 'ro');
    });

    test('does not claim other languages', () {
      expect(detectLanguage(_french), isNull);
      expect(detectLanguage(_german), isNull);
    });

    test('returns null for text too short to judge', () {
      expect(detectLanguage('The end.'), isNull);
      expect(detectLanguage(''), isNull);
    });
  });

  group('resolveBookLanguage', () {
    test('uses the text when the book declares nothing', () {
      expect(resolveBookLanguage(null, [_romanian]), 'ro');
      expect(resolveBookLanguage('  ', [_english]), 'en');
    });

    test('keeps a regional tag that agrees with the text', () {
      expect(resolveBookLanguage('en-GB', [_english]), 'en-GB');
      expect(resolveBookLanguage('ro_RO', [_romanian]), 'ro_RO');
    });

    test('corrects metadata that contradicts the text', () {
      expect(resolveBookLanguage('en', [_romanian]), 'ro');
      expect(resolveBookLanguage('ro', [_english]), 'en');
    });

    test('keeps the declared language when the text is undecided', () {
      expect(resolveBookLanguage('fr', [_french]), 'fr');
      expect(resolveBookLanguage(null, [_french]), isNull);
    });

    test('looks past a first chapter in another language', () {
      final chapters = ['© 2020 Editura. ISBN 978-0-00-000000-0', _romanian, _romanian];
      expect(resolveBookLanguage(null, chapters), 'ro');
    });
  });

  group('Romanian text repair', () {
    test('turns cedilla letters into comma-below letters', () {
      expect(normalizeRomanianDiacritics('Şi ţara aşa'), 'Și țara așa');
    });

    test('repairs text decoded with the wrong code page', () {
      expect(normalizeRomanianDiacritics('ºi þarã Þara ªi'), 'și țară Țara Și');
    });

    test('never changes the length of the text', () {
      const text = 'Şi ţara ºi þarã, sã fie.';
      expect(normalizeRomanianDiacritics(text).length, text.length);
    });

    test('folds diacritics away', () {
      expect(foldRomanianDiacritics('Până când țara și ÎNĂLȚIMEA'),
          'Pana cand tara si INALTIMEA');
    });
  });
}
