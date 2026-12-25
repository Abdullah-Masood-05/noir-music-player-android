/// What happens when a song ends by itself. Pure, so it can be tested without
/// a player.
library;

import 'package:just_audio/just_audio.dart' show LoopMode;

import 'play_queue.dart' show QueueEntry;

/// Whether playback stops at the end of the song instead of carrying on.
///
/// With repeat off it stops, unless the player moved on to a song queued by
/// hand. [queued] is that queue (empty with the Spotify-style queue off) and
/// [nextUid] the entry id of the song the player moved to, or null if there is
/// none. Repeat all and repeat one always carry on.
bool stopsAfterSong(
  LoopMode mode, {
  Iterable<QueueEntry> queued = const [],
  int? nextUid,
}) => mode == LoopMode.off && !queued.any((e) => e.uid == nextUid);
