/// Decodes a text file whose encoding nobody wrote down.
///
/// UTF-8 is tried first and is nearly always right. What is left over is the
/// pre-Unicode Windows encodings, and the two worth telling apart are 1250
/// (Central European, which is how older Romanian text files were saved) and
/// 1252 (Western European).
library;

import 'dart:convert';
import 'dart:typed_data';

/// 0x80-0x9F, which is punctuation in both code pages: curly quotes, dashes
/// and the ellipsis. Latin-1 leaves this range as invisible control codes.
const Map<int, int> _windowsPunctuation = {
  0x80: 0x20AC, 0x82: 0x201A, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020,
  0x87: 0x2021, 0x89: 0x2030, 0x8B: 0x2039, 0x91: 0x2018, 0x92: 0x2019,
  0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014,
  0x99: 0x2122, 0x9B: 0x203A,
};

/// Where Windows-1252 differs from Latin-1 and from Windows-1250.
const Map<int, int> _windows1252Only = {
  0x83: 0x0192, 0x88: 0x02C6, 0x8A: 0x0160, 0x8C: 0x0152, 0x8E: 0x017D,
  0x98: 0x02DC, 0x9A: 0x0161, 0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
};

/// Where Windows-1250 differs from Latin-1. Everything not listed is the same
/// character in both.
const Map<int, int> _windows1250Only = {
  0x8A: 0x0160, 0x8C: 0x015A, 0x8D: 0x0164, 0x8E: 0x017D, 0x8F: 0x0179,
  0x9A: 0x0161, 0x9C: 0x015B, 0x9D: 0x0165, 0x9E: 0x017E, 0x9F: 0x017A,
  0xA1: 0x02C7, 0xA2: 0x02D8, 0xA3: 0x0141, 0xA5: 0x0104, 0xAA: 0x015E,
  0xAF: 0x017B, 0xB2: 0x02DB, 0xB3: 0x0142, 0xB9: 0x0105, 0xBA: 0x015F,
  0xBC: 0x013D, 0xBD: 0x02DD, 0xBE: 0x013E, 0xBF: 0x017C, 0xC0: 0x0154,
  0xC3: 0x0102, 0xC5: 0x0139, 0xC6: 0x0106, 0xC8: 0x010C, 0xCA: 0x0118,
  0xCC: 0x011A, 0xCF: 0x010E, 0xD0: 0x0110, 0xD1: 0x0143, 0xD2: 0x0147,
  0xD5: 0x0150, 0xD8: 0x0158, 0xD9: 0x016E, 0xDB: 0x0170, 0xDE: 0x0162,
  0xE0: 0x0155, 0xE3: 0x0103, 0xE5: 0x013A, 0xE6: 0x0107, 0xE8: 0x010D,
  0xEA: 0x0119, 0xEC: 0x011B, 0xEF: 0x010F, 0xF0: 0x0111, 0xF1: 0x0144,
  0xF2: 0x0148, 0xF5: 0x0151, 0xF8: 0x0159, 0xF9: 0x016F, 0xFB: 0x0171,
  0xFE: 0x0163, 0xFF: 0x02D9,
};

/// ă, ș and ț in both cases, as Windows-1250 bytes. In Windows-1252 the same
/// bytes are ã, º, þ, Ã, ª and Þ, which Western European prose rarely uses
/// and never uses often.
const Set<int> _romanianBytes = {0xE3, 0xBA, 0xFE, 0xC3, 0xAA, 0xDE};

final RegExp _controlCharacters =
    RegExp('[\u0000-\u0008\u000B\u000E-\u001F\u007F]');

/// [text] without the control characters that have no place in a book. They
/// come from damaged files and odd PDF fonts, are never meant to be read, and
/// the text parser marks its headings with one. A form feed is a page break,
/// so it becomes a line break.
String stripControlCharacters(String text) =>
    text.replaceAll('\u000C', '\n').replaceAll(_controlCharacters, '');

String decodeText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }

  if (bytes.length >= 2) {
    if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16(bytes, littleEndian: true);
    }
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _decodeUtf16(bytes, littleEndian: false);
    }
  }

  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _decodeWindows(bytes, centralEuropean: _looksCentralEuropean(bytes));
  }
}

bool _looksCentralEuropean(Uint8List bytes) {
  var high = 0;
  var romanian = 0;
  for (final byte in bytes) {
    if (byte < 0x80) continue;
    high++;
    if (_romanianBytes.contains(byte)) romanian++;
  }
  // In Romanian text these six letters are well over a third of everything
  // outside ASCII; in French or German the same bytes barely appear.
  return high > 0 && romanian * 4 >= high;
}

String _decodeWindows(Uint8List bytes, {required bool centralEuropean}) {
  final specific = centralEuropean ? _windows1250Only : _windows1252Only;
  final units = Uint16List(bytes.length);

  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    units[i] = byte < 0x80
        ? byte
        : specific[byte] ?? _windowsPunctuation[byte] ?? byte;
  }

  return String.fromCharCodes(units);
}

String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
  final count = (bytes.length - 2) ~/ 2;
  final units = Uint16List(count);

  for (var i = 0; i < count; i++) {
    final first = bytes[2 + i * 2];
    final second = bytes[3 + i * 2];
    units[i] = littleEndian ? (second << 8) | first : (first << 8) | second;
  }

  return String.fromCharCodes(units);
}
