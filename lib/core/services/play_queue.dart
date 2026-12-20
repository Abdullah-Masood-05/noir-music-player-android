import 'dart:convert';
import 'dart:math';

/// A song as the play queue sees it: plain data, no Flutter or audio types,
/// so the queue rules can be tested on their own.
class QueueSong {
  const QueueSong({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.path,
    this.durationMs,
    this.artUri,
    this.videoId,
  });

  /// The media id: the MediaStore id for a local song.
  final String id;
  final String title;
  final String artist;
  final String album;

  /// Audio file path. Null for a Discover stream.
  final String? path;
  final int? durationMs;

  /// Remote cover, for a Discover stream.
  final String? artUri;

  /// The YouTube video a Discover stream plays, when known. Lyrics lookups
  /// use it to find the song's timed lyrics on YouTube Music.
  final String? videoId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'path': path,
    'durationMs': durationMs,
    'artUri': artUri,
    if (videoId != null) 'videoId': videoId,
  };

  /// Null when [json] is not a usable song.
  static QueueSong? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final title = json['title'];
    if (id == null || title is! String) return null;
    final path = json['path'];
    final duration = json['durationMs'];
    final art = json['artUri'];
    final video = json['videoId'];
    return QueueSong(
      id: id.toString(),
      title: title,
      artist: json['artist'] is String ? json['artist'] as String : '',
      album: json['album'] is String ? json['album'] as String : '',
      path: path is String && path.isNotEmpty ? path : null,
      durationMs: duration is int ? duration : null,
      artUri: art is String && art.isNotEmpty ? art : null,
      videoId: video is String && video.isNotEmpty ? video : null,
    );
  }
}

/// One place in the queue. The same song queued twice gives two entries, told
/// apart by [uid].
class QueueEntry {
  const QueueEntry(this.uid, this.song);

  final int uid;
  final QueueSong song;
}

/// What the queue sheet shows.
class QueueSnapshot {
  const QueueSnapshot({
    this.nowPlaying,
    this.manual = const [],
    this.upcoming = const [],
    this.label,
    this.shuffle = false,
  });

  static const empty = QueueSnapshot();

  final QueueEntry? nowPlaying;

  /// "Next in queue": songs added by hand, in play order.
  final List<QueueEntry> manual;

  /// "Next from <label>": the rest of the context, in play order.
  final List<QueueEntry> upcoming;

  /// Name of the context (playlist, album...), or null.
  final String? label;
  final bool shuffle;
}

/// The ordering rules of the Spotify-style queue.
///
/// The queue is a *context* (the list the user started playing: a playlist,
/// an album, the library) plus a *manual queue* of songs added with "Play
/// next" / "Add to queue". The play order is always
///
///     context up to and including the cursor
///     + the song playing, if it came from the manual queue
///     + the manual queue
///     + the rest of the context
///
/// so manual songs always come right after what is playing, whatever the
/// shuffle setting. Shuffle only reorders the context.
///
/// This class never touches the audio player. The audio handler applies
/// [playOrder] to just_audio and calls [onPlayed] when the player moves on.
class PlayQueue {
  PlayQueue({Random? random}) : _random = random ?? Random();

  final Random _random;
  int _nextUid = 1;

  /// The context in its original order.
  List<QueueEntry> _original = [];

  /// The context in play order (shuffled when [shuffle] is on).
  List<QueueEntry> _order = [];

  /// Index in [_order] of the context song playing, or last played while a
  /// manual song plays. -1 when no context song has played.
  int _cursor = -1;

  /// The manual song playing now, if any. It leaves the queue for good once
  /// playback moves on.
  QueueEntry? _playingManual;

  List<QueueEntry> _manual = [];
  bool _shuffle = false;
  String? _label;
  bool _contextEdited = false;

  bool get shuffle => _shuffle;
  String? get label => _label;

  /// True after songs were removed from or moved into the manual queue out of
  /// the context, so the context no longer matches the list it came from.
  bool get contextEdited => _contextEdited;

  /// The context in its original order.
  List<QueueEntry> get contextOriginal => List.unmodifiable(_original);

  /// Number of songs in the context as it was started.
  int get contextLength => _original.length;

  /// The entry playing now.
  QueueEntry? get current =>
      _playingManual ?? (_cursor >= 0 ? _order[_cursor] : null);

  /// The manual queue, next song first.
  List<QueueEntry> get manual => List.unmodifiable(_manual);

  /// The manual queue's songs, for saving.
  List<QueueSong> get manualSongs => [for (final e in _manual) e.song];

  /// Every entry in the order it plays.
  List<QueueEntry> get playOrder => [
    ..._order.take(_cursor + 1),
    ?_playingManual,
    ..._manual,
    ..._order.skip(_cursor + 1),
  ];

  /// Context songs still to play, in play order.
  List<QueueEntry> get upcoming => _order.sublist(_cursor + 1);

  QueueSnapshot snapshot() => QueueSnapshot(
    nowPlaying: current,
    manual: List.of(_manual),
    upcoming: upcoming,
    label: _label,
    shuffle: _shuffle,
  );

  static int _clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

  QueueEntry _entry(QueueSong song) => QueueEntry(_nextUid++, song);

  // ── Starting playback ────────────────────────────────────────────────────

  /// Starts a new context at [start]. The manual queue is kept and plays
  /// after the song at [start]. [shuffle] null keeps the current setting.
  /// Returns the new entries in original order.
  List<QueueEntry> startContext(
    List<QueueSong> songs,
    int start, {
    bool? shuffle,
    String? label,
  }) {
    if (shuffle != null) _shuffle = shuffle;
    _label = label;
    _playingManual = null;
    _contextEdited = false;
    _original = [for (final s in songs) _entry(s)];
    if (_original.isEmpty) {
      _order = [];
      _cursor = -1;
      return _original;
    }
    final first = _clamp(start, 0, _original.length - 1);
    if (_shuffle) {
      final rest = List.of(_original)..removeAt(first);
      rest.shuffle(_random);
      _order = [_original[first], ...rest];
      _cursor = 0;
    } else {
      _order = List.of(_original);
      _cursor = first;
    }
    return _original;
  }

  /// The entry at [index] of the context as it was started, or null.
  QueueEntry? originalAt(int index) =>
      index >= 0 && index < _original.length ? _original[index] : null;

  /// Forgets the context (and what is playing) but keeps the manual queue.
  void clearContext() {
    _original = [];
    _order = [];
    _cursor = -1;
    _playingManual = null;
    _label = null;
    _contextEdited = false;
  }

  /// Sets the queue up from a list already loaded in the player (used when
  /// the setting is switched on mid-playback). [songs] is in the player's
  /// order, [playIndices] gives the play order as indices into it and
  /// [currentIndex] is the song playing.
  void adopt(
    List<QueueSong> songs,
    List<int> playIndices,
    int currentIndex, {
    required bool shuffle,
    String? label,
  }) {
    _shuffle = shuffle;
    _label = label;
    _playingManual = null;
    _contextEdited = false;
    _original = [for (final s in songs) _entry(s)];
    _order = [for (final i in playIndices) _original[i]];
    _cursor = _order.indexOf(_original[currentIndex]);
  }

  // ── Manual queue ─────────────────────────────────────────────────────────

  /// Adds [songs] to the manual queue: at the front ("Play next", keeping
  /// their order) or at the back ("Add to queue").
  List<QueueEntry> enqueue(List<QueueSong> songs, {required bool next}) {
    final added = [for (final s in songs) _entry(s)];
    if (next) {
      _manual = [...added, ..._manual];
    } else {
      _manual = [..._manual, ...added];
    }
    return added;
  }

  /// Removes the manual queue. The context and the song playing stay.
  void clearManual() => _manual = [];

  /// Replaces the manual queue with [songs] (restoring it at launch).
  void restoreManual(List<QueueSong> songs) {
    _manual = [for (final s in songs) _entry(s)];
  }

  /// Removes upcoming entries (manual or context). The song playing and
  /// songs already played cannot be removed.
  bool remove(Set<int> uids) {
    var changed = false;
    final manualBefore = _manual.length;
    _manual = _manual.where((e) => !uids.contains(e.uid)).toList();
    changed = _manual.length != manualBefore;

    final doomed = <int>{
      for (var i = _cursor + 1; i < _order.length; i++)
        if (uids.contains(_order[i].uid)) _order[i].uid,
    };
    if (doomed.isNotEmpty) {
      _order = [
        for (var i = 0; i < _order.length; i++)
          if (i <= _cursor || !doomed.contains(_order[i].uid)) _order[i],
      ];
      _original = _original.where((e) => !doomed.contains(e.uid)).toList();
      _contextEdited = true;
      changed = true;
    }
    return changed;
  }

  /// Moves a manual queue entry; indices as after removal (the usual
  /// reorder-list convention once adjusted).
  void moveManual(int from, int to) {
    if (from == to || from < 0 || from >= _manual.length) return;
    final list = List.of(_manual);
    final item = list.removeAt(from);
    list.insert(_clamp(to, 0, list.length), item);
    _manual = list;
  }

  /// Moves an upcoming context song within the upcoming context songs.
  void moveUpcoming(int from, int to) {
    final base = _cursor + 1;
    final count = _order.length - base;
    if (from == to || from < 0 || from >= count) return;
    final list = List.of(_order);
    final item = list.removeAt(base + from);
    list.insert(base + _clamp(to, 0, count - 1), item);
    _order = list;
    if (!_shuffle) _original = List.of(_order);
    _contextEdited = true;
  }

  /// Moves the chosen entries to the very top of the manual queue, in the
  /// order they appear on the queue screen. Context songs become manual
  /// songs. Returns false if nothing changed.
  bool moveToTop(Set<int> uids) {
    final picked = <QueueEntry>[
      for (final e in _manual)
        if (uids.contains(e.uid)) e,
    ];
    final fromContext = <QueueEntry>[
      for (var i = _cursor + 1; i < _order.length; i++)
        if (uids.contains(_order[i].uid)) _order[i],
    ];
    if (picked.isEmpty && fromContext.isEmpty) return false;

    final rest = _manual.where((e) => !uids.contains(e.uid)).toList();
    if (fromContext.isNotEmpty) {
      final doomed = {for (final e in fromContext) e.uid};
      _order = [
        for (var i = 0; i < _order.length; i++)
          if (i <= _cursor || !doomed.contains(_order[i].uid)) _order[i],
      ];
      _original = _original.where((e) => !doomed.contains(e.uid)).toList();
      _contextEdited = true;
    }
    _manual = [
      ...picked,
      for (final e in fromContext) _entry(e.song),
      ...rest,
    ];
    return true;
  }

  // ── Shuffle ──────────────────────────────────────────────────────────────

  /// Turns shuffle on or off. Only the context changes: shuffling puts the
  /// context song at the cursor first and mixes the rest; turning it off
  /// restores the original order around that song.
  void setShuffle(bool value) {
    if (value == _shuffle) return;
    _shuffle = value;
    final anchor = _cursor >= 0 ? _order[_cursor] : null;
    if (value) {
      final rest = [
        for (final e in _original)
          if (e.uid != anchor?.uid) e,
      ]..shuffle(_random);
      _order = [?anchor, ...rest];
      _cursor = anchor == null ? -1 : 0;
    } else {
      _order = List.of(_original);
      _cursor = anchor == null
          ? -1
          : _order.indexWhere((e) => e.uid == anchor.uid);
    }
  }

  // ── Following playback ───────────────────────────────────────────────────

  /// The player moved to the entry [uid]. A manual song that was playing is
  /// dropped, and the cursor follows a context song. Jumping to a queued song
  /// keeps the queued songs before it: they stay in the queue and play after
  /// it, as after a jump to a context song. Returns true if anything changed.
  bool onPlayed(int uid) {
    if (_playingManual?.uid == uid) return false;
    if (_playingManual == null && _cursor >= 0 && _order[_cursor].uid == uid) {
      return false;
    }
    final k = _manual.indexWhere((e) => e.uid == uid);
    if (k >= 0) {
      _playingManual = _manual[k];
      _manual = [..._manual.take(k), ..._manual.skip(k + 1)];
      return true;
    }
    final p = _order.indexWhere((e) => e.uid == uid);
    if (p >= 0) {
      _cursor = p;
      _playingManual = null;
      return true;
    }
    return false;
  }

  // ── Saving ───────────────────────────────────────────────────────────────

  static String encodeSongs(List<QueueSong> songs) =>
      jsonEncode([for (final s in songs) s.toJson()]);

  /// Reads songs saved by [encodeSongs]. Anything unreadable is skipped, and
  /// so is any song [keep] rejects (for example a file that was deleted).
  static List<QueueSong> decodeSongs(
    String? raw, {
    bool Function(QueueSong song)? keep,
  }) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return [
        for (final item in data)
          if (QueueSong.fromJson(item) case final song?)
            if (keep == null || keep(song)) song,
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// One change to the player's playlist: remove [removeCount] sources at
/// [start], then insert [insert] there.
class ListEdit {
  const ListEdit({
    required this.start,
    required this.removeCount,
    this.insert = const [],
    this.beforePivot = false,
  });

  final int start;
  final int removeCount;
  final List<QueueEntry> insert;

  /// True for an edit in front of the song playing (it moves that song's
  /// index by [insert] minus [removeCount]).
  final bool beforePivot;
}

/// The edits that turn the loaded playlist ([loaded]: entry ids in playlist
/// order) into [wanted], around the song playing at [pivotIndex]. That song
/// is never removed or inserted: the part after it is edited first (so the
/// part before it keeps its indices), then the part before it. Only the
/// middle that differs is touched: entries unchanged at the start and the end
/// of each part are left alone. Returns null if [wanted] has no such song.
List<ListEdit>? planEdits(
  List<int> loaded,
  int pivotIndex,
  List<QueueEntry> wanted,
) {
  if (pivotIndex < 0 || pivotIndex >= loaded.length) return null;
  final at = wanted.indexWhere((e) => e.uid == loaded[pivotIndex]);
  if (at < 0) return null;
  final edits = <ListEdit>[];
  void plan(int offset, List<int> old, List<QueueEntry> next, bool before) {
    var prefix = 0;
    while (prefix < old.length &&
        prefix < next.length &&
        old[prefix] == next[prefix].uid) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < old.length - prefix &&
        suffix < next.length - prefix &&
        old[old.length - 1 - suffix] == next[next.length - 1 - suffix].uid) {
      suffix++;
    }
    final removeCount = old.length - prefix - suffix;
    final insert = next.sublist(prefix, next.length - suffix);
    if (removeCount == 0 && insert.isEmpty) return;
    edits.add(
      ListEdit(
        start: offset + prefix,
        removeCount: removeCount,
        insert: insert,
        beforePivot: before,
      ),
    );
  }

  plan(
    pivotIndex + 1,
    loaded.sublist(pivotIndex + 1),
    wanted.sublist(at + 1),
    false,
  );
  plan(0, loaded.sublist(0, pivotIndex), wanted.sublist(0, at), true);
  return edits;
}
