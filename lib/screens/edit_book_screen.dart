import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../providers/epub_providers.dart';
import '../services/book_parse_exception.dart';
import '../services/voice_matcher.dart';

/// Fixes what the file got wrong about itself: a PDF named after its file, an
/// author of "Unknown", a Romanian book that says it is English.
class EditBookScreen extends ConsumerStatefulWidget {
  final Book book;

  const EditBookScreen({super.key, required this.book});

  @override
  ConsumerState<EditBookScreen> createState() => _EditBookScreenState();
}

class _EditBookScreenState extends ConsumerState<EditBookScreen> {
  static const String _autoLanguage = '';

  late final TextEditingController _title =
      TextEditingController(text: widget.book.title);
  late final TextEditingController _author =
      TextEditingController(text: widget.book.author);

  /// A full language tag, or [_autoLanguage] to have it worked out from the
  /// text the next time the book is played.
  late String _language = widget.book.language ?? _autoLanguage;

  /// An image picked in this session, not yet copied into the app's storage.
  String? _newCover;

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  /// English and Romanian always, plus whatever the book already says it is,
  /// so opening this screen never silently changes a French book's language.
  Map<String, String> get _languages {
    final current = widget.book.language;
    final code = primaryLanguageCode(current);
    // A regional tag such as "en-GB" is kept as the value for its language,
    // so saving without touching the field does not flatten it to "en".
    final english = code == 'en' && current != null ? current : 'en';
    final romanian = code == 'ro' && current != null ? current : 'ro';

    return {
      _autoLanguage: 'Detect from the text',
      if (current != null && code != 'en' && code != 'ro') current: current,
      english: 'English',
      romanian: 'Romanian',
    };
  }

  Future<void> _pickCover() async {
    try {
      final path = await ref.read(filePickerServiceProvider).pickCoverImage();
      if (path == null || !mounted) return;
      setState(() => _newCover = path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = describeError(e));
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });

    final saved = await ref.read(libraryProvider.notifier).updateBookDetails(
          widget.book,
          title: _title.text,
          author: _author.text,
          language: _language == _autoLanguage ? null : _language,
          newCoverSource: _newCover,
        );

    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop();
      return;
    }

    // The notifier put the reason in the library state; show it here, where
    // the user is, and clear it so the library does not show it again.
    final message = ref.read(libraryProvider).errorMessage;
    ref.read(libraryProvider.notifier).dismissError();
    setState(() {
      _saving = false;
      _error = message ?? 'Could not save the changes.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final coverPath = _newCover ?? widget.book.coverImagePath;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit details'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (_saving) const LinearProgressIndicator(),
          Center(
            child: _CoverPreview(path: coverPath, onTap: _saving ? null : _pickCover),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton.icon(
              onPressed: _saving ? null : _pickCover,
              icon: const Icon(Icons.image_outlined),
              label: const Text('Change cover'),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Title',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _author,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Author',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _language,
            decoration: const InputDecoration(
              labelText: 'Language',
              helperText: 'Decides which voice reads this book.',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final entry in _languages.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _language = value);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

class _CoverPreview extends StatelessWidget {
  final String? path;
  final VoidCallback? onTap;

  const _CoverPreview({required this.path, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Icon(
        Icons.menu_book_rounded,
        size: 48,
        color: Theme.of(context).colorScheme.onSecondaryContainer,
      ),
    );

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 120,
        height: 180,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: path == null
            ? placeholder
            : Image.file(
                File(path!),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => placeholder,
              ),
      ),
    );
  }
}
