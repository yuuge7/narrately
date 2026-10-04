import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/pronunciation.dart';
import 'database_provider.dart';

/// The pronunciation dictionary, in the order the entries were added.
class PronunciationNotifier extends Notifier<List<Pronunciation>> {
  @override
  List<Pronunciation> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    final entries = await ref.read(databaseServiceProvider).getPronunciations();
    if (!ref.mounted) return;
    state = entries;
  }

  /// Adds an entry, or replaces the one with [id] when editing.
  Future<void> save({
    String? id,
    required String pattern,
    required String replacement,
    String? language,
    bool caseSensitive = false,
  }) async {
    final entry = Pronunciation(
      id: id ?? const Uuid().v4(),
      pattern: pattern.trim(),
      replacement: replacement.trim(),
      language: language,
      caseSensitive: caseSensitive,
    );

    await ref.read(databaseServiceProvider).savePronunciation(entry);

    final exists = state.any((e) => e.id == entry.id);
    state = exists
        ? [for (final e in state) if (e.id == entry.id) entry else e]
        : [...state, entry];
  }

  Future<void> delete(String id) async {
    await ref.read(databaseServiceProvider).deletePronunciation(id);
    state = state.where((e) => e.id != id).toList();
  }
}

final pronunciationProvider =
    NotifierProvider<PronunciationNotifier, List<Pronunciation>>(() {
  return PronunciationNotifier();
});
