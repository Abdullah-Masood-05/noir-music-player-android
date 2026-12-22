import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/audio_handler.dart' show AudioPlayerHandler;
import '../core/services/play_queue.dart';
import '../core/state/playback.dart';
import '../core/theme/app_theme.dart';
import 'now_playing_indicator.dart';
import 'song_artwork.dart';

/// The Spotify-style queue: "Now playing", "Next in queue" (songs added by
/// hand) and "Next from" (where the music came from). Rows can be dragged
/// to reorder, swiped left to remove and tapped to play; Edit selects several
/// to remove or move to the top.
class QueueSheet extends ConsumerStatefulWidget {
  const QueueSheet({super.key});

  @override
  ConsumerState<QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends ConsumerState<QueueSheet> {
  static const double _rowHeight = 64;

  bool _editing = false;
  final Set<int> _selected = {};

  AudioPlayerHandler? get _handler => ref.read(audioHandlerProvider);

  void _setEditing(bool value) {
    setState(() {
      _editing = value;
      _selected.clear();
    });
  }

  void _toggle(int uid) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.remove(uid)) _selected.add(uid);
    });
  }

  /// The selection, minus songs that left the queue since they were ticked.
  Set<int> _validSelection(QueueSnapshot snap) {
    final present = {
      for (final e in snap.manual) e.uid,
      for (final e in snap.upcoming) e.uid,
    };
    return _selected.intersection(present);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snap = ref.watch(queueSnapshotProvider).value ?? QueueSnapshot.empty;
    final hasUpcoming = snap.manual.isNotEmpty || snap.upcoming.isNotEmpty;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      minChildSize: 0.35,
      maxChildSize: 0.92,
      builder: (context, scrollController) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Queue', style: theme.textTheme.titleLarge),
                  ),
                  if (hasUpcoming || _editing)
                    TextButton(
                      onPressed: () => _setEditing(!_editing),
                      child: Text(_editing ? 'Done' : 'Edit'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: snap.nowPlaying == null && !hasUpcoming
                  ? Center(
                      child: Text(
                        'Nothing queued',
                        style: theme.textTheme.bodyMedium,
                      ),
                    )
                  : _list(theme, snap, scrollController),
            ),
            if (_editing) _editBar(theme, snap),
          ],
        );
      },
    );
  }

  Widget _list(
    ThemeData theme,
    QueueSnapshot snap,
    ScrollController scrollController,
  ) {
    final now = snap.nowPlaying;
    return CustomScrollView(
      controller: scrollController,
      slivers: [
        if (now != null) ...[
          _header(theme, 'Now playing'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: _rowHeight,
              child: _row(theme, now, current: true),
            ),
          ),
        ],
        if (snap.manual.isNotEmpty) ...[
          _header(
            theme,
            'Next in queue',
            action: _editing
                ? null
                : TextButton(
                    onPressed: () => _handler?.clearManualQueue(),
                    child: const Text('Clear queue'),
                  ),
          ),
          _entries(
            theme,
            snap.manual,
            onReorder: (from, to) => _handler?.moveManualEntry(from, to),
          ),
        ],
        if (snap.upcoming.isNotEmpty) ...[
          _header(
            theme,
            snap.label == null ? 'Up next' : 'Next from: ${snap.label}',
          ),
          _entries(
            theme,
            snap.upcoming,
            onReorder: (from, to) => _handler?.moveUpcomingEntry(from, to),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _header(ThemeData theme, String title, {Widget? action}) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 8, 2),
        child: SizedBox(
          height: 36,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ?action,
            ],
          ),
        ),
      ),
    );
  }

  /// One section's rows, built lazily. Outside Edit they can be reordered.
  Widget _entries(
    ThemeData theme,
    List<QueueEntry> entries, {
    required void Function(int from, int to) onReorder,
  }) {
    if (_editing) {
      return SliverFixedExtentList(
        itemExtent: _rowHeight,
        delegate: SliverChildBuilderDelegate((context, i) {
          final entry = entries[i];
          return KeyedSubtree(
            key: ValueKey('edit-${entry.uid}'),
            child: _row(theme, entry, selectable: true),
          );
        }, childCount: entries.length),
      );
    }
    return SliverReorderableList(
      itemCount: entries.length,
      itemExtent: _rowHeight,
      onReorder: (from, to) {
        if (to > from) to -= 1;
        HapticFeedback.selectionClick();
        onReorder(from, to);
      },
      itemBuilder: (context, i) {
        final entry = entries[i];
        return Dismissible(
          key: ValueKey('row-${entry.uid}'),
          direction: DismissDirection.endToStart,
          background: Container(
            color: theme.colorScheme.error,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 24),
            child: Icon(Icons.delete_outline, color: theme.colorScheme.onError),
          ),
          onDismissed: (_) => _handler?.removeFromQueue({entry.uid}),
          child: _row(
            theme,
            entry,
            trailing: ReorderableDragStartListener(
              index: i,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  Icons.drag_handle,
                  color: theme.iconTheme.color?.withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _row(
    ThemeData theme,
    QueueEntry entry, {
    bool current = false,
    bool selectable = false,
    Widget? trailing,
  }) {
    final primary = theme.colorScheme.primary;
    final songId = int.tryParse(entry.song.id);
    final placeholder = Container(
      color: primary.withValues(alpha: 0.12),
      child: Icon(Icons.music_note, color: primary),
    );
    final selected = _selected.contains(entry.uid);
    return Material(
      color: current ? primary.withValues(alpha: 0.08) : Colors.transparent,
      child: InkWell(
        onTap: current
            ? null
            : _editing
            ? () => _toggle(entry.uid)
            : () {
                HapticFeedback.selectionClick();
                _handler?.playQueueEntry(entry.uid);
              },
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            children: [
              if (_editing && selectable)
                Checkbox(
                  value: selected,
                  onChanged: (_) => _toggle(entry.uid),
                ),
              songId == null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(
                        AppTheme.thumbnailRadius,
                      ),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: placeholder,
                      ),
                    )
                  : SongArtwork(
                      id: songId,
                      size: 44,
                      borderRadius: BorderRadius.circular(
                        AppTheme.thumbnailRadius,
                      ),
                      placeholder: placeholder,
                    ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: current ? primary : null,
                        fontWeight: current ? FontWeight.w700 : null,
                      ),
                    ),
                    Text(
                      entry.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (current)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: NowPlayingIndicator(color: primary, size: 18),
                ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  Widget _editBar(ThemeData theme, QueueSnapshot snap) {
    final chosen = _validSelection(snap);
    final enabled = chosen.isNotEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                enabled ? '${chosen.length} selected' : 'Select songs',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            OutlinedButton.icon(
              onPressed: enabled
                  ? () {
                      _handler?.moveToQueueTop(chosen);
                      _setEditing(false);
                    }
                  : null,
              icon: const Icon(Icons.vertical_align_top),
              label: const Text('Move up'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: enabled
                  ? () {
                      _handler?.removeFromQueue(chosen);
                      _setEditing(false);
                    }
                  : null,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Remove'),
            ),
          ],
        ),
      ),
    );
  }
}
