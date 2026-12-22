import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../core/state/playback.dart';
import '../core/theme/app_theme.dart';
import 'queue_actions.dart';
import 'song_artwork.dart';

/// The songs of an album or artist; tapping one plays the whole list from
/// there.
class SourceSongList extends ConsumerWidget {
  const SourceSongList({
    super.key,
    required this.title,
    required this.songs,
    required this.emptyText,
    required this.subtitleOf,
    required this.onNavigateToPlayer,
  });

  final String title;
  final AsyncValue<List<SongModel>> songs;
  final String emptyText;
  final String Function(SongModel song) subtitleOf;
  final VoidCallback onNavigateToPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueOn = ref.watch(spotifyQueueProvider);
    final loaded = songs.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          // Queue every song of the album / artist.
          if (queueOn && loaded != null && loaded.isNotEmpty)
            QueueMenuButton(
              tooltip: 'Queue all songs',
              onSelected: (action) => addSongsToQueue(
                context,
                ref,
                loaded,
                next: action == QueueMenuAction.playNext,
                label: title,
              ),
            ),
        ],
      ),
      body: songs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error loading songs: $e')),
        data: (songs) {
          if (songs.isEmpty) return Center(child: Text(emptyText));
          return ListView.builder(
            itemCount: songs.length,
            itemBuilder: (context, index) {
              final song = songs[index];
              final tile = ListTile(
                leading: SongArtwork(
                  id: song.id,
                  size: 50,
                  borderRadius: BorderRadius.circular(AppTheme.thumbnailRadius),
                  placeholder: const Icon(Icons.music_note),
                ),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(subtitleOf(song)),
                trailing: queueOn
                    ? QueueMenuButton(
                        onSelected: (action) => addSongsToQueue(
                          context,
                          ref,
                          [song],
                          next: action == QueueMenuAction.playNext,
                          label: title,
                        ),
                      )
                    : null,
                onTap: () async {
                  onNavigateToPlayer();
                  final handler = ref.read(audioHandlerProvider);
                  if (handler == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Audio service is not ready yet. Please wait...',
                        ),
                        duration: Duration(seconds: 2),
                      ),
                    );
                    return;
                  }
                  handler.setQueue(songs, label: title);
                  await handler.playSongAt(index);
                },
              );
              if (!queueOn) return tile;
              // Swipe right to add the song to the end of the queue.
              return Dismissible(
                key: ValueKey('queue-${song.id}'),
                direction: DismissDirection.startToEnd,
                confirmDismiss: (_) async {
                  await addSongsToQueue(
                    context,
                    ref,
                    [song],
                    next: false,
                    label: title,
                  );
                  return false; // the row stays; it only queues the song
                },
                background: const _QueueSwipeBackground(),
                child: tile,
              );
            },
          );
        },
      ),
    );
  }
}

/// Shown behind a row while it is swiped right to add it to the queue.
class _QueueSwipeBackground extends StatelessWidget {
  const _QueueSwipeBackground();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Container(
      color: color.withValues(alpha: 0.18),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: 24),
      child: Icon(Icons.queue_music, color: color),
    );
  }
}
