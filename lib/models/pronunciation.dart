/// One entry in the pronunciation dictionary: whenever [pattern] is about to
/// be spoken, the engine is given [replacement] instead.
class Pronunciation {
  final String id;

  /// The word or phrase as it is written in the book.
  final String pattern;

  /// What to say in its place, spelled the way it should sound.
  final String replacement;

  /// Primary language subtag ("ro", "en") the entry is limited to, or null
  /// when it applies to every book. A name respelled for the English voice
  /// usually sounds wrong through the Romanian one.
  final String? language;

  final bool caseSensitive;

  Pronunciation({
    required this.id,
    required this.pattern,
    required this.replacement,
    this.language,
    this.caseSensitive = false,
  });

  /// Matches [pattern] as a whole word. `\b` is not used because it only
  /// knows ASCII: it sees a word boundary in the middle of "țară".
  late final RegExp regex = RegExp(
    '(?<![\\p{L}\\p{N}])${_patternSource(pattern)}(?![\\p{L}\\p{N}])',
    caseSensitive: caseSensitive,
    unicode: true,
  );

  /// Either spelling of ș and ț matches either spelling, so an entry typed on
  /// one keyboard still applies to a book typeset with the other.
  static String _patternSource(String pattern) {
    return RegExp.escape(pattern.trim())
        .replaceAll(RegExp('[șş]'), '[șş]')
        .replaceAll(RegExp('[ȘŞ]'), '[ȘŞ]')
        .replaceAll(RegExp('[țţ]'), '[țţ]')
        .replaceAll(RegExp('[ȚŢ]'), '[ȚŢ]')
        .replaceAll(RegExp(r'\s+'), r'\s+');
  }

  bool appliesTo(String? bookLanguage) {
    final scope = language;
    return scope == null || scope == bookLanguage;
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'pattern': pattern,
      'replacement': replacement,
      'language': language,
      'case_sensitive': caseSensitive ? 1 : 0,
    };
  }

  factory Pronunciation.fromMap(Map<String, dynamic> map) {
    return Pronunciation(
      id: map['id'] as String,
      pattern: map['pattern'] as String,
      replacement: map['replacement'] as String,
      language: map['language'] as String?,
      caseSensitive: (map['case_sensitive'] as int? ?? 0) == 1,
    );
  }
}
