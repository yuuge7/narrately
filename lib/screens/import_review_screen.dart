import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../providers/epub_providers.dart';
import '../theme/app_theme.dart';
import '../theme/shapes.dart';
import '../widgets/book_tile.dart';

/// Shows the books about to be imported, so a folder full of files can be
/// checked before any of it lands in the library.
class ImportReviewScreen extends ConsumerStatefulWidget {
  final List<String> paths;
  final bool fromFolder;

  const ImportReviewScreen({
    super.key,
    required this.paths,
    this.fromFolder = false,
  });

  @override
  ConsumerState<ImportReviewScreen> createState() => _ImportReviewScreenState();
}

class _ImportReviewScreenState extends ConsumerState<ImportReviewScreen> {
  late final Set<String> _selected = widget.paths.toSet();
  Set<String> _duplicates = const {};
  bool _checking = true;

  /// File sizes, read once rather than on every rebuild of the list.
  late final Map<String, int?> _sizes = {
    for (final path in widget.paths) path: _sizeOf(path),
  };

  static int? _sizeOf(String path) {
    try {
      return File(path).lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _checkDuplicates();
  }

  Future<void> _checkDuplicates() async {
    final found = await ref
        .read(libraryProvider.notifier)
        .alreadyInLibrary(widget.paths);
    if (!mounted) return;
    setState(() {
      _duplicates = found;
      _selected.removeAll(found);
      _checking = false;
    });
  }

  Future<void> _import() async {
    final chosen = [
      for (final path in widget.paths)
        if (_selected.contains(path)) path,
    ];
    Navigator.of(context).pop();
    await ref.read(libraryProvider.notifier).importPaths(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = widget.paths.length;
    final chosen = _selected.length;

    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent),
      extendBodyBehindAppBar: true,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.55),
              scheme.surface,
            ],
            stops: const [0, 0.6],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    Text(
                      count == 1 ? 'We found 1 book' : 'We found $count books',
                      style: theme.textTheme.displaySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.fromFolder
                          ? 'Every EPUB, PDF and text file in that folder and '
                                'its subfolders becomes a book.'
                          : 'Each file you picked becomes a book.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (_checking)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: Column(
                    children: [
                      const LinearProgressIndicator(),
                      const SizedBox(height: 8),
                      Text(
                        'Checking what is already in your library…',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  itemCount: count,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 3),
                  itemBuilder: (context, index) {
                    final path = widget.paths[index];
                    return _FoundBook(
                      path: path,
                      bytes: _sizes[path],
                      selected: _selected.contains(path),
                      duplicate: _duplicates.contains(path),
                      borderRadius: groupedRadius(index, count),
                      onChanged: (value) => setState(() {
                        if (value) {
                          _selected.add(path);
                        } else {
                          _selected.remove(path);
                        }
                      }),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                child: SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    onPressed: chosen == 0 || _checking ? null : _import,
                    child: Text(
                      chosen == 1 ? 'Add 1 book' : 'Add $chosen books',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: chosen == 0 || _checking
                            ? null
                            : scheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _FoundBook extends StatelessWidget {
  final String path;
  final int? bytes;
  final bool selected;
  final bool duplicate;
  final BorderRadius borderRadius;
  final ValueChanged<bool> onChanged;

  const _FoundBook({
    required this.path,
    required this.bytes,
    required this.selected,
    required this.duplicate,
    required this.borderRadius,
    required this.onChanged,
  });

  static String _size(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).ceil()} KB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final name = p.basenameWithoutExtension(path);
    final format = p.extension(path).replaceFirst('.', '').toUpperCase();
    final details = [
      format,
      if (bytes case final size?) _size(size),
      if (duplicate) 'Already in your library',
    ].join(' · ');
    final letter = name.isEmpty ? '?' : name.characters.first.toUpperCase();

    return Material(
      color: scheme.surfaceContainer,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: CheckboxListTile(
        value: selected,
        onChanged: (value) => onChanged(value ?? false),
        controlAffinity: ListTileControlAffinity.trailing,
        contentPadding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        secondary: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: duplicate
                ? scheme.surfaceContainerHighest
                : scheme.primaryContainer,
            shape: softCookieShape,
          ),
          child: Text(
            letter,
            style: theme.textTheme.titleMedium?.copyWith(
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
        title: Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(fontFamily: serifFamily),
        ),
        subtitle: Text(details),
      ),
    );
  }
}
