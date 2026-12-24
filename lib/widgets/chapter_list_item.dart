import 'package:flutter/material.dart';
import '../models/chapter.dart';
import '../services/listening_estimate.dart';

class ChapterListItem extends StatelessWidget {
  final Chapter chapter;
  final VoidCallback onTap;

  /// Words a minute the narration actually runs at for this book, speed
  /// included. The listening time shown is derived from it.
  final double wordsPerMinute;

  const ChapterListItem({
    super.key,
    required this.chapter,
    required this.onTap,
    this.wordsPerMinute = defaultWordsPerMinute,
  });

  @override
  Widget build(BuildContext context) {
    final length = durationForWords(
      chapter.wordCount,
      wordsPerMinute: wordsPerMinute,
      speed: 1.0,
    );

    return ListTile(
      title: Text(chapter.title),
      subtitle: Text(
        '${chapter.wordCount} ${chapter.wordCount == 1 ? 'word' : 'words'}'
        ' • ${formatDuration(length)}',
      ),
      leading: CircleAvatar(
        child: Text('${chapter.index + 1}'),
      ),
      onTap: onTap,
    );
  }
}
