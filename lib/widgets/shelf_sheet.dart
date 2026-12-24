import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../providers/shelf_provider.dart';
import '../services/book_parse_exception.dart';

/// Lets the user tick the shelves [book] belongs on, and make a new one.
Future<void> showShelfSheet(BuildContext context, Book book) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ShelfSheet(book: book),
  );
}

/// Asks for a shelf name. Returns null when cancelled or left empty.
Future<String?> askShelfName(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _ShelfNameDialog(title: title, initial: initial),
  );
  final trimmed = name?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

class _ShelfSheet extends ConsumerWidget {
  final Book book;

  const _ShelfSheet({required this.book});

  Future<void> _save(
    BuildContext context,
    ShelfNotifier notifier,
    Set<String> shelfIds,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await notifier.setBookShelves(book.id, shelfIds);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not save the shelves: ${describeError(e)}'),
        ),
      );
      // The message shows on the screen below.
      if (context.mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shelves = ref.watch(shelfProvider);
    final notifier = ref.read(shelfProvider.notifier);
    final current = shelves.shelvesOf(book.id);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text(
                'Shelves',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (shelves.shelves.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Shelves group books however you like: by language, by '
                  'series, or the ones you mean to hear next.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final shelf in shelves.shelves)
                    CheckboxListTile(
                      title: Text(shelf.name),
                      value: current.contains(shelf.id),
                      onChanged: (checked) {
                        final next = {
                          ...ref.read(shelfProvider).shelvesOf(book.id),
                        };
                        if (checked ?? false) {
                          next.add(shelf.id);
                        } else {
                          next.remove(shelf.id);
                        }
                        _save(context, notifier, next);
                      },
                    ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('New shelf'),
              onTap: () async {
                final name = await askShelfName(context, title: 'New shelf');
                if (name == null) return;
                final shelf = await notifier.create(name);
                if (shelf == null) return;
                if (!context.mounted) return;
                await _save(
                  context,
                  notifier,
                  {...ref.read(shelfProvider).shelvesOf(book.id), shelf.id},
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _ShelfNameDialog extends StatefulWidget {
  final String title;
  final String initial;

  const _ShelfNameDialog({required this.title, required this.initial});

  @override
  State<_ShelfNameDialog> createState() => _ShelfNameDialogState();
}

class _ShelfNameDialogState extends State<_ShelfNameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 40,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Name',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
