import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../lyrics/lyrics_cache.dart';
import '../lyrics/lyrics_model.dart';
import '../lyrics/lyrics_service.dart';
import 'playback.dart';
import 'settings.dart';

/// The lyrics lookups: sidecar files, embedded tags, the cache, LRCLIB and
/// YouTube Music.
final lyricsServiceProvider = Provider<LyricsService>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return LyricsService(
    client: client,
    appVersion: () async => (await PackageInfo.fromPlatform()).version,
    loadCache: () async {
      final folder = await getApplicationSupportDirectory();
      return LyricsCache.load(File('${folder.path}/lyrics-cache.json'));
    },
  );
});

/// Whether the player shows the lyrics instead of the artwork. Kept for the
/// session, so the panel is still there on the next song and when the player
/// is reopened.
final lyricsOpenProvider = NotifierProvider<LyricsOpenNotifier, bool>(
  LyricsOpenNotifier.new,
);

class LyricsOpenNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

/// What the lyrics panel shows.
enum LyricsStatus {
  /// Nothing asked for yet: no song, or the panel has not been opened.
  idle,
  loading,
  ready,
  instrumental,

  /// Every source answered and none has the song.
  notFound,

  /// A source could not be reached; trying again may work.
  unavailable,
}

class LyricsState {
  const LyricsState({
    this.status = LyricsStatus.idle,
    this.mediaId,
    this.query,
    this.lyrics,
    this.offsetMs = 0,
  });

  final LyricsStatus status;

  /// The now-playing item the status is about.
  final String? mediaId;
  final LyricsQuery? query;
  final Lyrics? lyrics;

  /// The song's timing offset in milliseconds; positive shows lyrics sooner.
  final int offsetMs;

  LyricsState copyWith({int? offsetMs}) => LyricsState(
    status: status,
    mediaId: mediaId,
    query: query,
    lyrics: lyrics,
    offsetMs: offsetMs ?? this.offsetMs,
  );
}

/// The lyrics of the playing song. A lookup starts when the song changes, but
/// only while the panel is open; otherwise it starts when the panel opens. A
/// result for a song that has since changed is dropped.
final lyricsControllerProvider =
    NotifierProvider<LyricsController, LyricsState>(LyricsController.new);

class LyricsController extends Notifier<LyricsState> {
  int _request = 0;
  LyricsCancel? _cancel;

  @override
  LyricsState build() {
    ref.listen<bool>(lyricsOpenProvider, (_, open) {
      if (open) refresh();
    });
    ref.listen<String?>(currentMediaIdProvider, (_, _) => refresh());
    ref.onDispose(() => _cancel?.cancelled = true);
    // Not inside build: a lookup changes the state.
    Future.microtask(refresh);
    return const LyricsState();
  }

  LyricsService get _service => ref.read(lyricsServiceProvider);

  /// Looks the playing song up, once per song, if the panel is open.
  void refresh() {
    final item = ref.read(mediaItemProvider).value;
    if (item == null) {
      _stop();
      state = const LyricsState();
      return;
    }
    if (!ref.read(lyricsOpenProvider)) {
      // Closed: forget the old song's lyrics, look up lazily on opening.
      if (state.mediaId != null && state.mediaId != item.id) {
        _stop();
        state = const LyricsState();
      }
      return;
    }
    if (state.mediaId == item.id && state.status != LyricsStatus.idle) return;
    unawaited(_lookup(item));
  }

  /// Looks the song up again. With [forget], what was cached for it and any
  /// lyrics the user picked are dropped first ("Use automatic").
  void retry({bool forget = false}) {
    final item = ref.read(mediaItemProvider).value;
    if (item == null) return;
    unawaited(_lookup(item, forget: forget));
  }

  void _stop() {
    _cancel?.cancelled = true;
    _cancel = null;
    _request++;
  }

  Future<void> _lookup(MediaItem item, {bool forget = false}) async {
    _stop();
    final cancel = _cancel = LyricsCancel();
    final request = _request;
    bool stale() => request != _request;
    state = LyricsState(status: LyricsStatus.loading, mediaId: item.id);
    try {
      final query = await _queryFor(item);
      if (stale()) return;
      if (forget) await _service.forget(query);
      final online = ref.read(settingsProvider).onlineLyrics;
      final outcome = await _service.resolve(
        query,
        online: online,
        cancel: cancel,
      );
      if (stale()) return;
      final offset = await _service.offsetFor(query);
      if (stale()) return;
      state = _stateFor(item.id, query, outcome, offset);
    } catch (_) {
      if (stale()) return;
      state = LyricsState(
        status: LyricsStatus.unavailable,
        mediaId: item.id,
      );
    }
  }

  static LyricsState _stateFor(
    String mediaId,
    LyricsQuery query,
    LyricsOutcome outcome,
    int offset,
  ) => switch (outcome) {
    LyricsFound(:final lyrics) => LyricsState(
      status: LyricsStatus.ready,
      mediaId: mediaId,
      query: query,
      lyrics: lyrics,
      offsetMs: offset,
    ),
    LyricsInstrumental() => LyricsState(
      status: LyricsStatus.instrumental,
      mediaId: mediaId,
      query: query,
      offsetMs: offset,
    ),
    LyricsNotFound() => LyricsState(
      status: LyricsStatus.notFound,
      mediaId: mediaId,
      query: query,
      offsetMs: offset,
    ),
    LyricsUnavailable() => LyricsState(
      status: LyricsStatus.unavailable,
      mediaId: mediaId,
      query: query,
      offsetMs: offset,
    ),
  };

  /// The song as the lookups see it. A Discover stream may not know its
  /// length yet; the player reports it a moment after it starts loading.
  Future<LyricsQuery> _queryFor(MediaItem item) async {
    var duration = item.duration;
    if (duration == null || duration <= Duration.zero) {
      duration = await _waitForDuration();
    }
    final path = item.extras?['path'];
    final videoId = item.extras?['videoId'];
    return LyricsQuery(
      path: path is String && path.isNotEmpty ? path : null,
      title: item.title,
      artist: item.artist ?? '',
      // Discover streams carry the placeholder album "Discover".
      album: item.album == 'Discover' ? '' : (item.album ?? ''),
      duration: duration ?? Duration.zero,
      videoId: videoId is String && videoId.isNotEmpty ? videoId : null,
    );
  }

  Future<Duration?> _waitForDuration() async {
    final handler = ref.read(audioHandlerProvider);
    if (handler == null) return null;
    try {
      return await handler.durationStream
          .where((d) => d != null && d > Duration.zero)
          .first
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // What the user can do about it

  /// Moves the song's lyrics [deltaMs] sooner (positive) or later, and
  /// remembers it for the song.
  Future<void> nudgeOffset(int deltaMs) => setOffset(state.offsetMs + deltaMs);

  Future<void> setOffset(int milliseconds) async {
    final query = state.query;
    if (query == null) return;
    final offset = milliseconds
        .clamp(-maxLyricsOffsetMs, maxLyricsOffsetMs)
        .toInt();
    state = state.copyWith(offsetMs: offset);
    await _service.saveOffset(query, offset);
  }

  /// Seeks to the time of lyric line [index], allowing for the offset.
  void seekToLine(int index) {
    final target = state.lyrics?.startPosition(index, state.offsetMs);
    if (target == null) return;
    ref.read(audioHandlerProvider)?.seek(target);
  }

  /// Uses a search result as the song's lyrics, now and from then on.
  Future<void> chooseCandidate(LyricsCandidate candidate) async {
    final query = state.query;
    final mediaId = state.mediaId;
    if (query == null || mediaId == null) return;
    _stop();
    state = _stateFor(mediaId, query, candidate.outcome, state.offsetMs);
    await _service.chooseCandidate(query, candidate);
  }

  /// Says the song has no lyrics, and keeps saying so.
  Future<void> markNoLyrics() async {
    final query = state.query;
    final mediaId = state.mediaId;
    if (query == null || mediaId == null) return;
    _stop();
    state = _stateFor(mediaId, query, const LyricsNotFound(), state.offsetMs);
    await _service.markNoLyrics(query);
  }
}

/// The index of the line to highlight, or null for plain lyrics and before
/// the first line. Watches the position through `select`, so it changes (and
/// rebuilds anything listening) only when the line changes, not on every
/// position tick.
final lyricsCurrentLineProvider = Provider<int?>((ref) {
  final lyrics = ref.watch(lyricsControllerProvider.select((s) => s.lyrics));
  final offset = ref.watch(lyricsControllerProvider.select((s) => s.offsetMs));
  if (lyrics == null || !lyrics.synced) return null;
  return ref.watch(
    positionProvider.select(
      (position) => lyrics.currentLine(position.value ?? Duration.zero, offset),
    ),
  );
});
