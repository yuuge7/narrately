import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/pronunciation.dart';
import '../providers/player_provider.dart';
import '../providers/pronunciation_provider.dart';

/// Languages an entry can be limited to. Null is "every book".
const Map<String?, String> _languageLabels = {
  null: 'All books',
  'en': 'English books',
  'ro': 'Romanian books',
};

class PronunciationScreen extends ConsumerWidget {
  const PronunciationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(pronunciationProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Pronunciations')),
      body: entries.isEmpty
          ? const _EmptyDictionary()
          : ListView.separated(
              padding: const EdgeInsets.only(top: 8, bottom: 96),
              itemCount: entries.length,
              separatorBuilder: (context, index) =>
                  const Divider(height: 1, indent: 16, endIndent: 16),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return ListTile(
                  title: Text(entry.pattern),
                  subtitle: Text(
                    '“${entry.replacement}” · '
                    '${_languageLabels[entry.language] ?? entry.language}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Delete',
                    onPressed: () => ref
                        .read(pronunciationProvider.notifier)
                        .delete(entry.id),
                  ),
                  onTap: () => _edit(context, entry),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, null),
        icon: const Icon(Icons.add),
        label: const Text('Add word'),
      ),
    );
  }

  Future<void> _edit(BuildContext context, Pronunciation? entry) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => PronunciationDialog(entry: entry),
    );
  }
}

class _EmptyDictionary extends StatelessWidget {
  const _EmptyDictionary();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.record_voice_over_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              'No pronunciations yet',
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'When the voice gets a name or a word wrong, add it here with '
              'the spelling that sounds right: “Hermione” as “Her-my-oh-nee”, '
              'or “Goethe” as “Ghiote”.',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Adds an entry, or edits [entry] when one is given. [initialPattern] fills
/// in the word when the dialog is opened from the text being read.
class PronunciationDialog extends ConsumerStatefulWidget {
  final Pronunciation? entry;
  final String? initialPattern;
  final String? initialLanguage;

  const PronunciationDialog({
    super.key,
    this.entry,
    this.initialPattern,
    this.initialLanguage,
  });

  @override
  ConsumerState<PronunciationDialog> createState() =>
      _PronunciationDialogState();
}

class _PronunciationDialogState extends ConsumerState<PronunciationDialog> {
  late final TextEditingController _pattern;
  late final TextEditingController _replacement;
  String? _language;
  bool _caseSensitive = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _pattern = TextEditingController(
      text: entry?.pattern ?? widget.initialPattern ?? '',
    );
    _replacement = TextEditingController(text: entry?.replacement ?? '');
    _caseSensitive = entry?.caseSensitive ?? false;

    final language = entry?.language ?? widget.initialLanguage;
    _language = _languageLabels.containsKey(language) ? language : null;
  }

  @override
  void dispose() {
    _pattern.dispose();
    _replacement.dispose();
    super.dispose();
  }

  bool get _canSave =>
      !_saving &&
      _pattern.text.trim().isNotEmpty && _replacement.text.trim().isNotEmpty;

  Future<void> _save() async {
    if (!_canSave) return;
    // A second tap while this is being written would add the word twice.
    setState(() => _saving = true);
    try {
      await ref.read(pronunciationProvider.notifier).save(
            id: widget.entry?.id,
            pattern: _pattern.text,
            replacement: _replacement.text,
            language: _language,
            caseSensitive: _caseSensitive,
          );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.entry == null ? 'Add pronunciation' : 'Edit pronunciation'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _pattern,
              autofocus: widget.entry == null && widget.initialPattern == null,
              decoration: const InputDecoration(
                labelText: 'Written as',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _replacement,
              autofocus: widget.initialPattern != null,
              decoration: InputDecoration(
                labelText: 'Say it as',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.volume_up_outlined),
                  tooltip: 'Hear it',
                  onPressed: _replacement.text.trim().isEmpty
                      ? null
                      : () => ref.read(playerProvider.notifier).preview(
                            _replacement.text,
                            language: _language,
                          ),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _language,
              decoration: const InputDecoration(
                labelText: 'Use in',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final entry in _languageLabels.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) => setState(() => _language = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Match capitals exactly'),
              value: _caseSensitive,
              onChanged: (value) => setState(() => _caseSensitive = value),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _canSave ? _save : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
