/// Repairs the two ways Romanian diacritics routinely arrive broken.
///
/// Both replacements are one character for one character, so every offset
/// into the text stays valid afterwards.
library;

/// ş/ţ with a cedilla are the Turkish letters that Windows-1250 offered in
/// place of the Romanian ș/ț with a comma below. A voice that knows Romanian
/// reads the comma forms reliably and the cedilla forms only sometimes.
const Map<String, String> _cedillaToComma = {
  'ş': 'ș',
  'Ş': 'Ș',
  'ţ': 'ț',
  'Ţ': 'Ț',
};

/// What a Windows-1250 Romanian file looks like after being read as
/// Windows-1252: "şi ţară" turns into "ºi þarã". None of these characters
/// occurs in correctly written Romanian.
const Map<String, String> _misdecoded = {
  'ã': 'ă',
  'Ã': 'Ă',
  'º': 'ș',
  'ª': 'Ș',
  'þ': 'ț',
  'Þ': 'Ț',
};

final RegExp _cedilla = RegExp('[şŞţŢ]');
final RegExp _cedillaOrMisdecoded = RegExp('[şŞţŢãÃºªþÞ]');

/// Only call this on text already known to be Romanian: `ã` is a real letter
/// in Portuguese and `þ` in Icelandic.
String normalizeRomanianDiacritics(String text) {
  if (!_cedillaOrMisdecoded.hasMatch(text)) return text;
  return text.replaceAllMapped(_cedillaOrMisdecoded, (match) {
    final char = match.group(0)!;
    return _cedillaToComma[char] ?? _misdecoded[char] ?? char;
  });
}

/// The cedilla repair on its own, which is safe on text of any language that
/// is being compared against Romanian.
String normalizeCedillas(String text) {
  if (!_cedilla.hasMatch(text)) return text;
  return text.replaceAllMapped(
    _cedilla,
    (match) => _cedillaToComma[match.group(0)!]!,
  );
}

/// Strips Romanian diacritics, so "până" and "pana" compare equal. A large
/// share of Romanian ebooks are typed without them.
String foldRomanianDiacritics(String text) {
  return text.replaceAllMapped(RegExp('[ăâîșțĂÂÎȘȚşţŞŢ]'), (match) {
    switch (match.group(0)!) {
      case 'ă' || 'â':
        return 'a';
      case 'Ă' || 'Â':
        return 'A';
      case 'î':
        return 'i';
      case 'Î':
        return 'I';
      case 'ș' || 'ş':
        return 's';
      case 'Ș' || 'Ş':
        return 'S';
      case 'ț' || 'ţ':
        return 't';
      default:
        return 'T';
    }
  });
}
