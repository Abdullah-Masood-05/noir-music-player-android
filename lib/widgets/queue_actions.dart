import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/audio_handler.dart' show QueueAddResult;
import '../core/state/playback.dart';
import '../core/state/settings.dart';

/// Whether the Spotify-style queue (Settings → Playback) is on. Song menus
/// show "Play next" / "Add to queue" only while it is.
final spotifyQueueProvider = Provider<bool>(
  (ref) => ref.watch(settingsProvider.select((s) => s.spotifyQueue)),
);

/// What a song menu can do with the queue.
enum QueueMenuAction { playNext, addToQueue }

/// The two queue entries for a song or list menu.
List<PopupMenuEntry<QueueMenuAction>> queueMenuItems() => const [
  PopupMenuItem(
    value: QueueMenuAction.playNext,
    child: ListTile(
      leading: Icon(Icons.playlist_play),
      title: Text('Play next'),
      contentPadding: EdgeInsets.zero,
    ),
  ),
  PopupMenuItem(
    value: QueueMenuAction.addToQueue,
    child: ListTile(
      leading: Icon(Icons.queue_music),
      title: Text('Add to queue'),
      contentPadding: EdgeInsets.zero,
    ),
  ),
];

/// A small menu button with just the two queue actions, for rows that have no
/// menu of their own and for list headers (an album or playlist).
class QueueMenuButton extends StatelessWidget {
  const QueueMenuButton({super.key, required this.onSelected, this.tooltip});

  final ValueChanged<QueueMenuAction> onSelected;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopupMenuButton<QueueMenuAction>(
      tooltip: tooltip ?? 'More',
      icon: Icon(
        Icons.more_vert,
        color: theme.iconTheme.color?.withValues(alpha: 0.55),
      ),
      onSelected: onSelected,
      itemBuilder: (_) => queueMenuItems(),
    );
  }
}

/// Sends [songs] (library songs: SongModel / PlaylistSong) to the queue and
/// says what happened in a SnackBar. With nothing playing they start playing.
/// [label] names their source (for the queue sheet in that case).
Future<void> addSongsToQueue(
  BuildContext context,
  WidgetRef ref,
  List<dynamic> songs, {
  required bool next,
  String? label,
}) async {
  final handler = ref.read(audioHandlerProvider);
  if (handler == null || songs.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final result = await handler.queueSongs(songs, next: next, label: label);
  if (result == QueueAddResult.ignored) return;
  final text = switch (result) {
    QueueAddResult.startedPlaying => 'Playing',
    _ when songs.length > 1 =>
      next
          ? 'Playing ${songs.length} songs next'
          : 'Added ${songs.length} songs to queue',
    _ => next ? 'Playing next' : 'Added to queue',
  };
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      duration: const Duration(seconds: 2),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}
