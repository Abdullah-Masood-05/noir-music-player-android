import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/playlist_model.dart';
import 'end_of_song.dart';
import 'media_controls.dart';
import 'now_playing.dart';
import 'play_queue.dart';
import 'playback_recovery.dart';
import '../state/settings.dart';

/// Starts the audio service. The handler reads and updates settings through
/// [container], the same container the UI uses.
Future<AudioPlayerHandler> initAudioService(ProviderContainer container) {
  final seekInterval = container.read(settingsProvider).seekInterval;
  return AudioService.init(
    builder: () => AudioPlayerHandler(container),
    config: AudioServiceConfig(
      androidNotificationChannelId: 'com.example.noir_player.channel.audio',
      androidNotificationChannelName: 'Noir Player',
      // Keep the notification ongoing and the service in the foreground even
      // while paused. This stops aggressive OEM memory management (e.g.
      // OxygenOS) from killing the backgrounded process, which otherwise leaves
      // the app frozen / unable to play when reopened from recents.
      androidNotificationOngoing: true,
      androidShowNotificationBadge: true,
      // Monochrome mark: small notification icons are drawn as a silhouette,
      // so the full-colour launcher icon showed as a blob.
      androidNotificationIcon: 'drawable/ic_stat_noir',
      // The seek step comes from Settings. AudioPlayerHandler overrides
      // fastForward / rewind to read it live; this only seeds the iOS
      // lock-screen skip buttons, which pick it up on the next launch.
      fastForwardInterval: seekInterval,
      rewindInterval: seekInterval,
    ),
  );
}

/// The queue in the order it will play (shuffled when shuffle is on).
class UpNext {
  const UpNext({
    required this.items,
    required this.queueIndices,
    required this.currentPosition,
  });

  static const empty = UpNext(items: [], queueIndices: [], currentPosition: -1);

  /// Songs in play order.
  final List<MediaItem> items;

  /// For each entry of [items], its index in the queue (for jumping to it).
  final List<int> queueIndices;

  /// Position of the playing song in [items], or -1.
  final int currentPosition;
}

/// What happened when a song was sent to the queue.
enum QueueAddResult {
  /// Added to the queue.
  queued,

  /// Nothing was playing, so the song started playing instead.
  startedPlaying,

  /// The Spotify-style queue is off, or there was nothing to add.
  ignored,
}

class AudioPlayerHandler extends BaseAudioHandler {
  final ProviderContainer _container;

  AppSettings get _settings => _container.read(settingsProvider);

  // Native Android equalizer, attached to the player's audio pipeline.
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  late final AudioPlayer _player = AudioPlayer(
    audioPipeline: AudioPipeline(androidAudioEffects: [_equalizer]),
  );
  final OnAudioQuery _audioQuery = OnAudioQuery();

  AndroidEqualizer get equalizer => _equalizer;
  bool _equalizerApplied = false;

  /// Raw queue (SongModel / PlaylistSong), parallel to the published [queue].
  List<dynamic> _songs = [];

  /// True once the just_audio playlist matches [_songs].
  bool _sourceMatchesQueue = false;

  /// Cache of songId -> artwork file uri so we only extract artwork once.
  final Map<int, Uri?> _artCache = {};

  /// Whether the user wants playback to continue — used to auto-resume after a
  /// phone-call interruption ends.
  bool _playIntent = false;

  /// Set when another app (YouTube, a call...) takes audio focus, cleared
  /// once focus comes back on its own. See [_reclaimFocusIfLost].
  bool _focusInterrupted = false;

  // ---------------------------------------------------------------------------
  // Recovery from player failures (see "Recovery" below)
  // ---------------------------------------------------------------------------

  /// Another app holds audio focus (not just ducking us): nothing is retried.
  bool _focusElsewhere = false;

  /// Something is loaded and not deliberately stopped or cleared, so the
  /// media session must stay. See [publishedState].
  bool _live = false;

  /// The loaded source has loaded once, so a failure is recovery's job. While
  /// a new one loads, errors belong to whoever asked for it.
  bool _armed = false;

  /// A reload is waiting or running.
  bool _recovering = false;
  bool _attempting = false;
  Timer? _retryTimer;

  /// Bumped whenever recovery is called off; a reload under way checks it
  /// after every await.
  int _recoveryGen = 0;
  final RecoveryPolicy _policy = RecoveryPolicy();
  final ReconnectingNotice _notice = ReconnectingNotice();
  final StreamController<bool> _reconnectingCtl = StreamController.broadcast();
  bool _reconnecting = false;

  /// Consecutive watchdog ticks with the player idle but playing.
  int _idleTicks = 0;

  /// The source last seen playing and how far it got.
  IndexedAudioSource? _keptSource;
  Duration _keptPosition = Duration.zero;

  static const _kReloadTimeout = Duration(seconds: 30);

  static const _kLastSong = 'playback.lastSong';

  /// MediaItem extra holding a local song's file path, so the song that is
  /// actually playing can be saved without relying on [_songs] (the Library
  /// replaces that list when it loads, even while a restored song is loaded).
  static const _kPathExtra = 'path';

  /// True while [restoreLastSong] runs, so it can't overwrite the saved
  /// position with the not-yet-restored one.
  bool _restoring = false;

  // ---------------------------------------------------------------------------
  // Repeat off (see "End of a song" below)
  // ---------------------------------------------------------------------------

  /// True while going back to a song that just ended: the player is briefly on
  /// the next one, which nothing may show or take from the queue.
  bool _stopping = false;

  /// Bumped when another song is chosen, which calls off going back.
  int _endGen = 0;

  /// Time since a song was last chosen, by hand or by a load.
  final Stopwatch _sinceChosen = Stopwatch()..start();

  // ---------------------------------------------------------------------------
  // Spotify-style queue state (used only while the setting is on)
  // ---------------------------------------------------------------------------

  /// Whether the Spotify-style queue is in use. Follows the setting.
  bool _queueMode = false;

  /// The ordering rules: context + manual queue. When [_queueMode] is on, the
  /// just_audio playlist always holds [PlayQueue.playOrder] and just_audio's
  /// own shuffle stays off (shuffling is done by the model instead).
  PlayQueue _model = PlayQueue();

  /// Entry ids of the sources loaded in the player, in playlist order. The
  /// handler is the only thing that changes the playlist, so this mirrors it.
  List<int> _loaded = [];

  /// True once the player's playlist was built from [_model].
  bool _sourcesLoaded = false;

  /// Counts the [playStream] calls that reached the player.
  int _streamRequests = 0;

  /// Songs handed to [setQueue], played by [playSongAt].
  List<dynamic> _pendingSongs = const [];
  String? _pendingLabel;

  /// The list the current context was started from, so tapping another song
  /// of it only seeks instead of rebuilding the playlist.
  List<dynamic>? _loadedSongs;

  /// Queue edits run one at a time, in order.
  Future<void> _chain = Future.value();

  final StreamController<bool> _shuffleCtl = StreamController.broadcast();
  final StreamController<QueueSnapshot> _snapshotCtl =
      StreamController.broadcast();
  QueueSnapshot _snapshot = QueueSnapshot.empty;
  Timer? _publishTimer;

  static const _kManualQueue = 'playback.manualQueue';

  /// MediaItem extra holding the queue entry id of a source.
  static const _kUidExtra = 'uid';

  /// MediaItem extra holding the YouTube video id of a Discover stream.
  static const _kVideoIdExtra = 'videoId';

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  /// Whether a stream is silent because its connection was lost. Emits the
  /// current value first, then only changes.
  Stream<bool> get reconnectingStream async* {
    yield _reconnecting;
    yield* _reconnectingCtl.stream;
  }

  AudioPlayerHandler(this._container) {
    _queueMode = _settings.spotifyQueue;
    _player.setLoopMode(LoopMode.all);
    _player.setSpeed(_settings.playbackSpeed);
    _configureAudioSession();

    // Periodically remember the current song + position so it can be resumed
    // on next launch.
    Timer.periodic(const Duration(seconds: 5), (_) {
      if (_player.playing) _saveLastSong();
    });

    // A fatal player error leaves just_audio idle but still "playing".
    _player.errorStream.listen((e) {
      debugPrint('❌ Player error ${e.code} at item ${e.index}: ${e.message}');
      _onFailure();
    });
    Timer.periodic(const Duration(seconds: 1), (_) => _watch());
    // Repeat off: stop when a song ends. A move to another song is reported
    // here before the current-index listeners hear of it, so [_stopping] is
    // set by the time they run.
    _player.positionDiscontinuityStream.listen(_onDiscontinuity);
    _player.processingStateStream.listen(_onProcessingState);
    // A change of song takes the reconnecting notice down.
    mediaItem.listen((_) => _updateReconnecting());

    // Drive the audio_service playback state (notification, lock screen,
    // system media controls) from just_audio's events.
    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (Object e, StackTrace st) =>
          debugPrint('❌ Playback event error: $e'),
    );

    // Whenever the current track changes, update the now-playing MediaItem
    // (title/artist/album + lazily-loaded artwork).
    _player.currentIndexStream.listen(
      _updateMediaItemForIndex,
      onError: (Object e, StackTrace st) =>
          debugPrint('❌ currentIndex error: $e'),
    );

    // Keep the MediaItem duration in sync once just_audio knows it.
    _player.durationStream.listen(
      (duration) {
        final item = mediaItem.value;
        if (_stopping) return; // the length of the song after
        if (item != null && duration != null && item.duration != duration) {
          mediaItem.add(item.copyWith(duration: duration));
        }
      },
      onError: (Object e, StackTrace st) => debugPrint('❌ duration error: $e'),
    );

    // Reflect loop / shuffle changes in the published state immediately.
    _player.loopModeStream.listen((_) => _broadcastState());
    _player.shuffleModeEnabledStream.listen((enabled) {
      if (!_queueMode) _shuffleCtl.add(enabled);
      _broadcastState();
    });

    // The queue follows the player: when it moves to another song, the song
    // it left (if it was queued by hand) leaves the queue.
    _player.currentIndexStream.listen(
      (_) => _run(_syncTask),
      onError: (Object e, StackTrace st) {},
    );

    // Rebuild the media controls as soon as the seek settings change, not on
    // the next playback event.
    _container.listen<AppSettings>(
      settingsProvider,
      (_, next) => _onSettingsChanged(next),
    );
  }

  // ---------------------------------------------------------------------------
  // Playback state broadcasting
  // ---------------------------------------------------------------------------

  // Seek settings the published controls were last built with.
  bool? _shownSeekButtons;
  int? _shownSeekSeconds;

  void _onSettingsChanged(AppSettings settings) {
    if (settings.spotifyQueue != _queueMode) {
      _queueMode = settings.spotifyQueue;
      _run(_queueMode ? _enterQueueMode : _leaveQueueMode);
    }
    if (settings.seekButtonsInNotification != _shownSeekButtons ||
        settings.seekIntervalSeconds != _shownSeekSeconds) {
      _broadcastState();
    }
  }

  void _broadcastState([PlaybackEvent? event]) {
    if (_stopping) return; // published once back on the song that ended
    _trackPosition();
    _updateReconnecting();
    final shown = publishedState(
      _player.processingState,
      playing: _player.playing,
      live: _live,
      recovering: _recovering,
      intent: _playIntent,
    );
    final playing = shown.playing;
    final settings = _settings;
    _shownSeekButtons = settings.seekButtonsInNotification;
    _shownSeekSeconds = settings.seekIntervalSeconds;

    // Buttons shown in the notification, and the actions the system UI
    // (lock screen / expanded media player / OxygenOS dynamic island) is
    // allowed to invoke.
    final spec = buildMediaControls(
      playing: playing,
      showSeek: settings.seekButtonsInNotification,
      seekSeconds: settings.seekIntervalSeconds,
    );

    playbackState.add(
      playbackState.value.copyWith(
        controls: spec.controls,
        systemActions: spec.systemActions,
        androidCompactActionIndices: spec.compactIndices,
        processingState: shown.state,
        playing: playing,
        updatePosition: _resumePosition,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        repeatMode: _repeatMode(),
        shuffleMode: shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        queueIndex: event?.currentIndex ?? _player.currentIndex,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // MediaItem / artwork
  // ---------------------------------------------------------------------------

  Future<void> _updateMediaItemForIndex(int? index) async {
    if (index == null || index < 0 || _stopping) return;

    // Take the item from the player's own sources: the published queue can be
    // replaced (the Library sets it when it loads) while an older source, such
    // as a restored last song, is still the one loaded.
    final sequence = _player.sequence;
    final tag = index < sequence.length ? sequence[index].tag : null;
    MediaItem item;
    if (index < queue.value.length &&
        (tag is! MediaItem || queue.value[index].id == tag.id)) {
      item = queue.value[index]; // may already carry artwork
    } else if (tag is MediaItem) {
      item = tag;
    } else {
      return;
    }
    // This runs on every playback event. For the song already showing, only
    // add what's new (its length once loaded), so the progress bar works.
    final current = mediaItem.value;
    final update = nowPlayingUpdate(
      current: current,
      item: item,
      loadedDuration: _loadedDuration(index),
    );
    if (current != null && current.id == item.id) {
      if (update != null) mediaItem.add(update);
      return;
    }
    // A new song: emit immediately so the title/artist update even before
    // artwork loads.
    item = update ?? item;
    mediaItem.add(item);
    _saveLastSong();

    if (item.artUri != null) return;

    final songId = int.tryParse(item.id);
    if (songId == null) return;

    final uri = await _loadArtUri(songId);
    if (uri == null) return;

    item = item.copyWith(artUri: uri);

    // Update the cached queue entry.
    if (index < queue.value.length && queue.value[index].id == item.id) {
      final newQueue = List<MediaItem>.from(queue.value);
      newQueue[index] = item;
      queue.add(newQueue);
    }

    // Only update the now-playing item if it's still this song, keeping
    // what it learned while the artwork loaded (such as its length).
    final now = mediaItem.value;
    if (now != null && now.id == item.id) {
      mediaItem.add(now.copyWith(artUri: uri));
    }
  }

  /// The player's length for the song at [index], once it has loaded. Read
  /// from that song's own source, which starts without a length and gets one
  /// only from its own playback events, so a previous song's length (still in
  /// the last event while a new song loads) is never used.
  Duration? _loadedDuration(int index) {
    final sequence = _player.sequence;
    if (index >= sequence.length) return null;
    final event = _player.playbackEvent;
    final loaded =
        event.processingState == ProcessingState.ready ||
        event.processingState == ProcessingState.completed;
    return loaded && event.currentIndex == index
        ? sequence[index].duration
        : null;
  }

  /// Extract embedded artwork and persist it to a cache file, returning a
  /// `file://` uri the notification/lock-screen can render.
  Future<Uri?> _loadArtUri(int songId) async {
    if (_artCache.containsKey(songId)) return _artCache[songId];

    try {
      final bytes = await _audioQuery.queryArtwork(
        songId,
        ArtworkType.AUDIO,
        format: ArtworkFormat.JPEG,
        size: 512,
      );

      if (bytes == null || bytes.isEmpty) {
        _artCache[songId] = null;
        return null;
      }

      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/artwork_$songId.jpg');
      if (!await file.exists()) {
        await file.writeAsBytes(bytes, flush: true);
      }

      final uri = Uri.file(file.path);
      _artCache[songId] = uri;
      return uri;
    } catch (e) {
      debugPrint('❌ Error loading artwork for $songId: $e');
      _artCache[songId] = null;
      return null;
    }
  }

  MediaItem _toMediaItem(dynamic song) {
    if (song is SongModel) {
      return MediaItem(
        id: song.id.toString(),
        title: song.title,
        artist: _cleanTag(song.artist) ?? 'Unknown Artist',
        album: _cleanTag(song.album) ?? '',
        duration: song.duration != null
            ? Duration(milliseconds: song.duration!)
            : null,
        extras: {_kPathExtra: song.data},
      );
    } else if (song is PlaylistSong) {
      return MediaItem(
        id: song.id.toString(),
        title: song.title,
        artist: song.artist,
        album: '',
        duration: song.duration != null
            ? Duration(milliseconds: song.duration!)
            : null,
        extras: {_kPathExtra: song.data},
      );
    }
    throw Exception('Unsupported song type');
  }

  /// MediaStore reports missing tags as the literal "<unknown>"; treat that
  /// (and blanks) as absent so the notification / Now Bar / island never
  /// shows "<unknown>" as the artist line.
  static String? _cleanTag(String? value) {
    final v = value?.trim();
    if (v == null || v.isEmpty || v == '<unknown>') return null;
    return v;
  }

  String _pathOf(dynamic song) {
    if (song is SongModel) return song.data;
    if (song is PlaylistSong) return song.data;
    throw Exception('Unsupported song type');
  }

  // ---------------------------------------------------------------------------
  // Public queue API (used by the UI screens)
  // ---------------------------------------------------------------------------

  /// Sets the songs [playSongAt] plays from. [label] names where they come
  /// from (a playlist, an album...) for the queue sheet.
  void setQueue(List<dynamic> songs, {String? label}) {
    if (_queueMode) {
      _pendingSongs = songs;
      _pendingLabel = label;
      return;
    }
    _songs = songs;
    _sourceMatchesQueue = false;
    queue.add(songs.map(_toMediaItem).toList());
    debugPrint('🎶 Queue set with ${songs.length} songs');
  }

  Future<void> playSongAt(int index) async {
    if (_queueMode) return _playPendingAt(index);
    if (_songs.isEmpty || index < 0 || index >= _songs.length) return;

    try {
      await _dropRecovery();
      if (!_sourceMatchesQueue) {
        _live = true;
        _armed = false;
        final children = _songs
            .map(
              (s) =>
                  AudioSource.uri(Uri.file(_pathOf(s)), tag: _toMediaItem(s)),
            )
            .toList();
        await _player.setAudioSources(
          children,
          initialIndex: index,
          initialPosition: Duration.zero,
        );
        _armed = true;
        _sourceMatchesQueue = true;
        _initEqualizer();
      } else {
        await _player.seek(Duration.zero, index: index);
      }
      _playIntent = true;
      await _reclaimFocusIfLost();
      await _play();
    } catch (e) {
      debugPrint('❌ Error playing song at $index: $e');
      // A missing or broken file: paused, with no retries.
      if (!_armed && e is! PlayerInterruptedException) {
        await _settleFailedLoad();
      }
    }
  }

  /// Play a single song (wraps it in a one-item queue).
  Future<void> playSong(dynamic song, {String? label}) async {
    setQueue([song], label: label);
    await playSongAt(0);
  }

  /// Play a remote stream (e.g. a Discover track) through the main player, so it
  /// appears in the player, mini-player and notification and is fully
  /// controllable.
  ///
  /// [source] builds the audio source for links that need more than a plain
  /// GET (YouTube's, fetched the way NewPipe does).
  ///
  /// With the Spotify-style queue on, the stream replaces the context but the
  /// songs queued by hand stay and play after it.
  ///
  /// When [cancelled] turns true while the stream loads, it isn't played: if
  /// nothing was touched yet the song before stays, otherwise the stream is
  /// cleared like a failed one.
  Future<void> playStream({
    required String id,
    required String url,
    required String title,
    required String artist,
    String? artUri,
    String? videoId,
    AudioSource Function(MediaItem item)? source,
    bool Function()? cancelled,
  }) async {
    bool stopped() => cancelled?.call() ?? false;
    // Set once this call starts changing what's loaded.
    var request = 0;
    Future<bool> abandoned() async {
      if (!stopped()) return false;
      // A newer stream owns the player now.
      if (request == _streamRequests) await _clearStream(id);
      return true;
    }

    if (_queueMode) {
      Future<void> load() => _enqueue(() async {
        if (stopped()) return;
        request = ++_streamRequests;
        final entry = _model.startContext([
          QueueSong(
            id: id,
            title: title,
            artist: artist,
            album: 'Discover',
            artUri: (artUri != null && artUri.isNotEmpty) ? artUri : null,
            videoId: videoId,
          ),
        ], 0).first;
        _loadedSongs = null;
        final item = _mediaItemOf(entry);
        mediaItem.add(item);
        await _loadFromModel(
          currentSource:
              source?.call(item) ?? AudioSource.uri(Uri.parse(url), tag: item),
        );
      });
      try {
        await load();
      } catch (e) {
        if (await abandoned()) return;
        // The caller retries or clears it; recovery stays out.
        if (e is! PlayerInterruptedException) await _settleFailedLoad();
        rethrow;
      }
      if (request == 0 || await abandoned()) return;
      _playIntent = true;
      await _reclaimFocusIfLost();
      if (await abandoned()) return;
      unawaited(
        _play().catchError((Object e) {
          if (kDebugMode) debugPrint('Discover playback stopped: $e');
        }),
      );
      return;
    }
    if (stopped()) return;
    request = ++_streamRequests;
    final item = MediaItem(
      id: id,
      title: title,
      artist: artist,
      album: 'Discover',
      artUri: (artUri != null && artUri.isNotEmpty)
          ? Uri.tryParse(artUri)
          : null,
      extras: videoId == null ? null : {_kVideoIdExtra: videoId},
    );
    _songs = [];
    _sourceMatchesQueue = false;
    queue.add([item]);
    mediaItem.add(item);
    try {
      await _dropRecovery();
      // A newer stream may have started while the reload was being stopped.
      if (request != _streamRequests) return;
      _live = true;
      _armed = false;
      await _player.setAudioSources(
        [source?.call(item) ?? AudioSource.uri(Uri.parse(url), tag: item)],
        initialIndex: 0,
        initialPosition: Duration.zero,
      );
    } catch (e) {
      if (await abandoned()) return;
      if (e is! PlayerInterruptedException) await _settleFailedLoad();
      rethrow;
    }
    if (await abandoned()) return;
    _armed = true;
    _initEqualizer();
    _playIntent = true;
    await _reclaimFocusIfLost();
    if (await abandoned()) return;
    // play() only completes when playback stops, so waiting for it kept
    // Discover's loading spinner going for the whole song. The song is
    // loaded by now; loading errors were thrown above.
    unawaited(
      _play().catchError((Object e) {
        if (kDebugMode) debugPrint('Discover playback stopped: $e');
      }),
    );
  }

  /// Play [songs] from the start, or in a random order from a random song.
  Future<void> playAll(
    List<dynamic> songs, {
    bool shuffle = false,
    String? label,
  }) async {
    if (songs.isEmpty) return;
    if (_queueMode) {
      await _playContext(
        songs,
        shuffle ? Random().nextInt(songs.length) : 0,
        label: label,
        shuffle: shuffle,
      );
      return;
    }
    setQueue(songs, label: label);
    await playSongAt(shuffle ? Random().nextInt(songs.length) : 0);
    if (shuffle) {
      // Shuffle around the song now playing, so it stays first.
      await _player.shuffle();
    }
    await _player.setShuffleModeEnabled(shuffle);
  }

  /// The queue in play order, for the player's "Up next" sheet.
  Stream<UpNext> get upNextStream => _player.sequenceStateStream.map((state) {
    final sequence = state.sequence;
    final order =
        state.shuffleModeEnabled &&
            state.shuffleIndices.length == sequence.length
        ? state.shuffleIndices
        : List<int>.generate(sequence.length, (i) => i);
    final items = <MediaItem>[];
    final indices = <int>[];
    for (final i in order) {
      final tag = sequence[i].tag;
      if (tag is MediaItem) {
        items.add(tag);
        indices.add(i);
      }
    }
    return UpNext(
      items: items,
      queueIndices: indices,
      currentPosition: indices.indexOf(state.currentIndex ?? -1),
    );
  });

  /// Gives the item [id] its artwork if it is still the one loaded (a
  /// Discover cover found after playback started), so the player,
  /// notification and lock screen show it.
  void setArtwork(String id, Uri artUri) {
    final current = mediaItem.value;
    if (current == null || current.id != id || current.artUri != null) return;
    final withArt = current.copyWith(artUri: artUri);
    mediaItem.add(withArt);
    final items = queue.value;
    if (items.isNotEmpty && items.first.id == id) {
      queue.add([withArt, ...items.skip(1)]);
    }
  }

  /// After the Discover stream [id] failed to load: stop, and clear it from
  /// the mini player, notification and queue rather than leave it showing as
  /// the song playing. Nothing happens if another song has started since.
  /// Also used when the user cancels a stream that is still loading.
  Future<void> clearFailedStream(String id) async {
    if (mediaItem.value?.id != id) return;
    await _clearStream(id);
  }

  /// [clearFailedStream], also for a stream whose item is already cleared but
  /// whose source may still be loaded.
  Future<void> _clearStream(String id) async {
    final request = _streamRequests;
    // Another song, or a newer stream (even of the same song), has taken over.
    bool takenOver() =>
        request != _streamRequests ||
        (mediaItem.value != null && mediaItem.value!.id != id);
    if (takenOver()) return;
    _cancelStopping();
    _playIntent = false;
    _live = false;
    _armed = false;
    _endRecovery();
    // Gone from the mini player at once; stopping can take a moment.
    mediaItem.add(null);
    await _player.stop();
    if (takenOver()) return;
    mediaItem.add(null);
    queue.add(const []);
    _songs = [];
    _sourceMatchesQueue = false;
    if (_queueMode) {
      // The songs queued by hand stay; the failed stream was the context.
      _model.clearContext();
      _sourcesLoaded = false;
      _loaded = [];
      _loadedSongs = null;
      _emitSnapshot();
    }
    // Already idle after a failure, stop() reports nothing: say it here.
    _broadcastState();
  }

  Future<void> playNext() => skipToNext();

  Future<void> playPrevious() => skipToPrevious();

  // ---------------------------------------------------------------------------
  // Repeat / shuffle
  // ---------------------------------------------------------------------------

  Stream<LoopMode> get loopModeStream => _player.loopModeStream;
  Stream<bool> get shuffleModeStream async* {
    yield shuffleEnabled;
    yield* _shuffleCtl.stream;
  }
  LoopMode get loopMode => _player.loopMode;
  bool get shuffleEnabled =>
      _queueMode ? _model.shuffle : _player.shuffleModeEnabled;

  /// Cycle repeat mode: all → one → off → all.
  Future<void> cycleRepeatMode() {
    final next = switch (_player.loopMode) {
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
      LoopMode.off => LoopMode.all,
    };
    return _player.setLoopMode(next);
  }

  Future<void> toggleShuffle() async {
    if (_queueMode) return _setQueueShuffle(!_model.shuffle);
    final enabled = !_player.shuffleModeEnabled;
    if (enabled) await _player.shuffle();
    await _player.setShuffleModeEnabled(enabled);
  }

  AudioServiceRepeatMode _repeatMode() => switch (_player.loopMode) {
    LoopMode.off => AudioServiceRepeatMode.none,
    LoopMode.one => AudioServiceRepeatMode.one,
    LoopMode.all => AudioServiceRepeatMode.all,
  };

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) {
    return _player.setLoopMode(switch (repeatMode) {
      AudioServiceRepeatMode.none => LoopMode.off,
      AudioServiceRepeatMode.one => LoopMode.one,
      _ => LoopMode.all,
    });
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode != AudioServiceShuffleMode.none;
    if (_queueMode) return _setQueueShuffle(enabled);
    if (enabled) await _player.shuffle();
    await _player.setShuffleModeEnabled(enabled);
  }

  // ---------------------------------------------------------------------------
  // audio_service overrides (notification / lock screen / system media)
  // ---------------------------------------------------------------------------

  @override
  Future<void> skipToNext() async {
    // Nothing loaded but songs are queued (a restored queue): start them.
    if (_queueMode && !_sourcesLoaded && await _startFromQueue()) return;
    await _changeSong(_player.seekToNext);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_queueMode && !_sourcesLoaded && await _startFromQueue()) return;
    await _changeSong(_player.seekToPrevious);
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (_queueMode) {
      if (!_sourcesLoaded && await _startFromQueue()) return;
      // The published queue is the real play order, so this is a player index.
      await _dropRecovery();
      await _run(() => _player.seek(Duration.zero, index: index));
      return _startPlayback();
    }
    if (_songs.isEmpty && index >= 0 && index < _player.sequence.length) {
      // The queue was loaded without the app's own list (the setting was just
      // switched off): the sheet's indices are player indices.
      await _dropRecovery();
      await _player.seek(Duration.zero, index: index);
      return _startPlayback();
    }
    return playSongAt(index);
  }

  @override
  Future<void> play() async {
    _playIntent = true;
    // Asked for by hand: a fresh attempt with a fresh budget.
    final dropped = _endRecovery(hold: true);
    _policy.reset();
    final loaded = _player.sequence.isNotEmpty;
    if (loaded) _live = true;
    await _reclaimFocusIfLost(freshOutput: true);
    if (!_playIntent) return;
    if (loaded &&
        (dropped || _player.processingState == ProcessingState.idle)) {
      // After a failure just_audio can be idle yet "playing", where play()
      // does nothing: stop first, so it loads again.
      _armed = true;
      await _player.stop();
      if (!_playIntent) return;
      await _seekToKept();
      if (!_playIntent) return;
    }
    // play() does nothing at the very end of a song: start it again.
    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero);
      if (!_playIntent) return;
    }
    return _play();
  }

  /// After another app took audio focus, drop Noir Player's old focus
  /// request before playing, so playing asks Android for focus again.
  ///
  /// audio_session keeps its request after a temporary loss and then reports
  /// success on the next play without asking again. Playing without focus
  /// while the other app holds it leaves the player faded to silence on
  /// Android 12+: the song runs with no sound until a new track starts.
  ///
  /// With [freshOutput] (resuming the paused song) the native player is also
  /// released, so play rebuilds it at the same song and position: a new audio
  /// output that Android hasn't faded, whatever kind of focus loss it was.
  Future<void> _reclaimFocusIfLost({bool freshOutput = false}) async {
    if (!_focusInterrupted) return;
    _focusInterrupted = false;
    _focusElsewhere = false;
    try {
      await (await AudioSession.instance).setActive(false);
    } catch (e) {
      debugPrint('❌ Releasing audio focus failed: $e');
    }
    if (freshOutput &&
        !_player.playing &&
        _player.processingState != ProcessingState.idle) {
      try {
        await _player.stop(); // play() reloads at the current position
      } catch (e) {
        debugPrint('❌ Releasing the player failed: $e');
      }
    }
  }

  @override
  Future<void> pause() {
    _playIntent = false;
    _updateReconnecting();
    _saveLastSong();
    // A reload may have stopped the player, where pause() does nothing.
    if (_recovering) return _settle();
    return _player.pause();
  }

  /// Media keys (headset, and system panels that send keys instead of
  /// session commands). Play/pause follows the player's own state, not the
  /// last published one, so a key can't be read the wrong way round.
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        return _player.playing || _recovering ? pause() : play();
      case MediaButton.next:
        return skipToNext();
      case MediaButton.previous:
        return skipToPrevious();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    _trackPosition();
    _keptPosition = position;
    if (_recovering) {
      // The reload goes there; seeking now would fight it.
      _broadcastState();
    } else {
      await _player.seek(position);
    }
    _saveLastSong(); // a seek while paused is otherwise not remembered
  }

  @override
  Future<void> fastForward() => _seekBy(_settings.seekInterval);

  @override
  Future<void> rewind() => _seekBy(-_settings.seekInterval);

  Future<void> _seekBy(Duration offset) async {
    final duration = _player.duration ?? Duration.zero;
    var target = _resumePosition + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    await seek(target);
  }

  /// Change playback speed and persist it.
  @override
  Future<void> setSpeed(double speed) async {
    await _player.setSpeed(speed);
    await _container.read(settingsProvider.notifier).setPlaybackSpeed(speed);
  }

  /// Apply the saved equalizer settings once the native effect is ready
  /// (its parameters resolve only after the first audio source loads).
  Future<void> _initEqualizer() async {
    if (_equalizerApplied) return;
    _equalizerApplied = true;
    try {
      await _equalizer.setEnabled(_settings.equalizerEnabled);
      final params = await _equalizer.parameters;
      final saved = _settings.equalizerBandGains;
      for (var i = 0; i < params.bands.length && i < saved.length; i++) {
        await params.bands[i].setGain(saved[i]);
      }
    } catch (e) {
      debugPrint('❌ Equalizer init failed: $e');
      _equalizerApplied = false; // allow a retry on the next track
    }
  }

  @override
  Future<void> stop() async {
    _cancelStopping();
    _playIntent = false;
    _saveLastSong();
    _live = false;
    _armed = false;
    _endRecovery();
    _updateReconnecting();
    await _player.stop();
    _broadcastState(); // idle: the one time the session should go
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    if (_settings.stopOnAppSwipe) {
      await stop();
    }
    await super.onTaskRemoved();
  }

  // ---------------------------------------------------------------------------
  // Audio focus / interruptions
  // ---------------------------------------------------------------------------

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      // just_audio pauses on interruption begin; resume on end when the user
      // still intends to play and the "resume after a call" setting is on.
      session.interruptionEventStream.listen((event) {
        // A loss of focus starts an interruption; regaining it ends one.
        _focusInterrupted = event.begin;
        _focusElsewhere =
            event.begin && event.type != AudioInterruptionType.duck;
        if (_focusElsewhere && _recovering) unawaited(_settle());
        if (!event.begin &&
            event.type == AudioInterruptionType.pause &&
            _playIntent &&
            _settings.resumeAfterCall) {
          unawaited(_resume());
        }
      });
      // Headphones or car Bluetooth gone: just_audio pauses; nothing here may
      // start playing again on the phone's speaker.
      session.becomingNoisyEventStream.listen((_) => unawaited(pause()));
    } catch (e) {
      debugPrint('❌ Audio session config failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Resume-last-song persistence
  // ---------------------------------------------------------------------------

  /// Save the current song and position now (e.g. when the app is backgrounded).
  void saveLastSong() => _saveLastSong();

  void _saveLastSong() {
    if (_restoring) return;
    final item = mediaItem.value;
    // Only local songs carry a path; Discover streams are not remembered.
    final path = item?.extras?[_kPathExtra];
    if (item == null || path is! String || path.isEmpty) return;
    final data = jsonEncode({
      'id': item.id,
      'title': item.title,
      'artist': item.artist,
      'album': item.album,
      'path': path,
      'durationMs': item.duration?.inMilliseconds,
      'positionMs': _resumePosition.inMilliseconds,
    });
    SharedPreferences.getInstance().then((p) => p.setString(_kLastSong, data));
  }

  /// Restore the last played song (paused, at its saved position) on launch.
  Future<void> restoreLastSong() async {
    _restoring = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLastSong);
      if (raw == null) return;

      final data = jsonDecode(raw) as Map<String, dynamic>;
      final path = data['path'] as String?;
      if (path == null || !await File(path).exists()) return;

      final item = MediaItem(
        id: (data['id'] ?? '').toString(),
        title: (data['title'] ?? '') as String,
        artist: (data['artist'] ?? '') as String,
        album: (data['album'] ?? '') as String,
        duration: data['durationMs'] != null
            ? Duration(milliseconds: data['durationMs'] as int)
            : null,
        extras: {_kPathExtra: path},
      );

      final position = Duration(milliseconds: (data['positionMs'] ?? 0) as int);
      mediaItem.add(item);
      if (_queueMode) {
        // The restored song is the context; the saved queue plays after it.
        await _enqueue(() async {
          _model.startContext([_songFromItem(item)], 0);
          _loadedSongs = null;
          await _loadFromModel(position: position);
        });
      } else {
        queue.add([item]);
        _live = true;
        await _player.setAudioSources(
          [AudioSource.uri(Uri.file(path), tag: item)],
          initialIndex: 0,
          initialPosition: position,
        );
        _armed = true;
        _initEqualizer();
        // The next library tap rebuilds the real queue.
        _sourceMatchesQueue = false;
        _songs = [];
      }

      // Restore the artwork too, so the paused notification / lock screen /
      // Now Bar shows the cover instead of a blank tile until the next track.
      final songId = int.tryParse(item.id);
      if (songId != null) {
        final uri = await _loadArtUri(songId);
        final current = mediaItem.value;
        if (uri != null && current != null && current.id == item.id) {
          final withArt = current.copyWith(artUri: uri);
          // Only touch the queue if it still starts with the restored song.
          if (queue.value.isNotEmpty && queue.value.first.id == item.id) {
            queue.add([withArt, ...queue.value.skip(1)]);
          }
          mediaItem.add(withArt);
        }
      }
    } catch (e) {
      debugPrint('❌ Error restoring last song: $e');
    } finally {
      _restoring = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Spotify-style queue
  //
  // While the setting is on, the just_audio playlist always holds the play
  // order of [_model] (context + songs queued by hand), and just_audio's own
  // shuffle stays off: shuffling is done by the model, so what the queue sheet
  // shows, what skip next / previous do and what the notification lists are
  // always the same order. Edits change the playlist in place (insert /
  // remove), never rebuild it, so the song playing is not interrupted.
  // ---------------------------------------------------------------------------

  /// What the queue sheet shows. Emits the current state first.
  Stream<QueueSnapshot> get queueSnapshotStream async* {
    yield _snapshot;
    yield* _snapshotCtl.stream;
  }

  void _emitSnapshot() {
    _snapshot = _model.snapshot();
    if (!_snapshotCtl.isClosed) _snapshotCtl.add(_snapshot);
  }

  /// Runs [task] after the queue edits before it, so edits never overlap.
  Future<T> _enqueue<T>(Future<T> Function() task) {
    final result = _chain.then((_) => task());
    _chain = result.then<void>((_) {}, onError: (Object e, StackTrace st) {});
    return result;
  }

  /// [_enqueue] for work nobody waits on: an error is logged, not thrown.
  Future<void> _run(Future<void> Function() task) =>
      _enqueue(task).catchError((Object e) {
        debugPrint('❌ Queue update failed: $e');
      });

  QueueSong _songOf(dynamic song) {
    if (song is SongModel) {
      return QueueSong(
        id: song.id.toString(),
        title: song.title,
        artist: _cleanTag(song.artist) ?? 'Unknown Artist',
        album: _cleanTag(song.album) ?? '',
        path: song.data,
        durationMs: song.duration,
      );
    } else if (song is PlaylistSong) {
      return QueueSong(
        id: song.id.toString(),
        title: song.title,
        artist: song.artist,
        path: song.data,
        durationMs: song.duration,
      );
    }
    throw Exception('Unsupported song type');
  }

  QueueSong _songFromItem(MediaItem item) {
    final path = item.extras?[_kPathExtra];
    return QueueSong(
      id: item.id,
      title: item.title,
      artist: item.artist ?? '',
      album: item.album ?? '',
      path: path is String && path.isNotEmpty ? path : null,
      durationMs: item.duration?.inMilliseconds,
      artUri: item.artUri?.toString(),
      videoId: item.extras?[_kVideoIdExtra] as String?,
    );
  }

  MediaItem _mediaItemOf(QueueEntry entry) {
    final song = entry.song;
    final songId = int.tryParse(song.id);
    final artUri = song.artUri;
    final durationMs = song.durationMs;
    return MediaItem(
      id: song.id,
      title: song.title,
      artist: song.artist,
      album: song.album,
      duration: durationMs == null ? null : Duration(milliseconds: durationMs),
      artUri: artUri != null
          ? Uri.tryParse(artUri)
          : (songId != null ? _artCache[songId] : null),
      extras: {
        if (song.path != null) _kPathExtra: song.path,
        if (song.videoId != null) _kVideoIdExtra: song.videoId,
        _kUidExtra: entry.uid,
      },
    );
  }

  AudioSource _sourceOf(QueueEntry entry) =>
      AudioSource.uri(Uri.file(entry.song.path!), tag: _mediaItemOf(entry));

  /// The play order without entries the player can't load (a Discover stream
  /// is only kept if it is already loaded).
  List<QueueEntry> _playableOrder([Set<int> alsoLoaded = const {}]) {
    final order = _model.playOrder;
    if (order.every((e) => e.song.path != null)) return order;
    final keep = {..._loaded, ...alsoLoaded};
    return [
      for (final e in order)
        if (e.song.path != null || keep.contains(e.uid)) e,
    ];
  }

  /// Builds the player's playlist from the model, starting at the model's
  /// current song. [currentSource] is the source of a Discover stream.
  Future<void> _loadFromModel({
    Duration position = Duration.zero,
    AudioSource? currentSource,
  }) async {
    final current = _model.current;
    if (current == null) return;
    final kept = <QueueEntry>[];
    final sources = <AudioSource>[];
    for (final entry in _playableOrder({current.uid})) {
      final AudioSource? source = entry.song.path != null
          ? _sourceOf(entry)
          : (entry.uid == current.uid ? currentSource : null);
      if (source == null) continue;
      kept.add(entry);
      sources.add(source);
    }
    final initial = kept.indexWhere((e) => e.uid == current.uid);
    if (initial < 0) return;
    _loaded = [for (final e in kept) e.uid];
    _sourcesLoaded = false;
    await _dropRecovery();
    _live = true;
    _armed = false;
    await _player.setAudioSources(
      sources,
      initialIndex: initial,
      initialPosition: position,
    );
    _armed = true;
    _sourcesLoaded = true;
    _initEqualizer();
    _emitSnapshot();
    _publishQueue();
  }

  /// Publishes the play order to the system media session, shortly after the
  /// last change so a burst of edits publishes once.
  void _schedulePublishQueue() {
    _publishTimer?.cancel();
    _publishTimer = Timer(const Duration(milliseconds: 300), _publishQueue);
  }

  void _publishQueue() {
    _publishTimer?.cancel();
    if (!_queueMode || !_sourcesLoaded) return;
    queue.add([for (final e in _playableOrder()) _mediaItemOf(e)]);
  }

  /// Rebuilds [_loaded] from the player's own sources (after an edit failed
  /// half way).
  void _resyncMirror() {
    _loaded = [
      for (final source in _player.sequence)
        switch (source.tag) {
          MediaItem(:final extras) when extras?[_kUidExtra] is int =>
            extras![_kUidExtra] as int,
          _ => -1,
        },
    ];
  }

  /// Changes the player's playlist to match the model, around the song now
  /// playing: that song is never touched. Only the entries that differ are
  /// removed or inserted (see [planEdits]), so adding a song to a long queue
  /// is cheap. If the player moves to another song while an edit runs, the
  /// rest is dropped and the sync starts again from the new state.
  Future<void> _applyDiff() async {
    if (!_sourcesLoaded) return;
    final index = _player.currentIndex;
    if (index == null || index >= _loaded.length) return;
    final edits = planEdits(_loaded, index, _playableOrder());
    if (edits == null || edits.isEmpty) return;
    var pivot = index;
    var changed = false;
    try {
      for (final edit in edits) {
        final now = _player.currentIndex ?? -1;
        if (now != pivot ||
            (now >= edit.start && now < edit.start + edit.removeCount)) {
          _run(_syncTask);
          break;
        }
        final end = edit.start + edit.removeCount;
        if (edit.removeCount > 0) {
          await _player.removeAudioSourceRange(edit.start, end);
          _loaded.removeRange(edit.start, end);
        }
        if (edit.insert.isNotEmpty) {
          await _player.insertAudioSources(edit.start, [
            for (final e in edit.insert) _sourceOf(e),
          ]);
          _loaded.insertAll(edit.start, [for (final e in edit.insert) e.uid]);
        }
        changed = true;
        if (edit.beforePivot) {
          pivot += edit.insert.length - edit.removeCount;
        } else if (_player.currentIndex != pivot) {
          _run(_syncTask);
          break;
        }
      }
    } catch (e) {
      debugPrint('❌ Queue edit failed: $e');
      _resyncMirror();
    }
    if (changed) _schedulePublishQueue();
  }

  /// Follows the player: tells the model which song it is on (so a queued
  /// song that was playing leaves the queue) and brings the playlist back in
  /// line with the model.
  Future<void> _syncTask() async {
    // While going back to a song that ended, the queue must not move on.
    if (!_queueMode || !_sourcesLoaded || _stopping) return;
    final index = _player.currentIndex;
    if (index != null &&
        index < _loaded.length &&
        _model.onPlayed(_loaded[index])) {
      _emitSnapshot();
      _persistManual();
    }
    await _applyDiff();
  }

  /// After the model was edited: show it, save it and update the playlist.
  Future<void> _commit() {
    _emitSnapshot();
    _persistManual();
    return _run(_syncTask);
  }

  void _persistManual() {
    if (!_queueMode) return;
    final data = PlayQueue.encodeSongs(_model.manualSongs);
    SharedPreferences.getInstance().then(
      (p) => p.setString(_kManualQueue, data),
    );
  }

  Future<void> _startPlayback() async {
    _playIntent = true;
    await _reclaimFocusIfLost();
    unawaited(
      _play().catchError((Object e) {
        debugPrint('❌ Playback stopped: $e');
      }),
    );
  }

  /// Starts [songs] as the new context at [start]. The songs queued by hand
  /// are kept and play after that song.
  Future<void> _playContext(
    List<dynamic> songs,
    int start, {
    String? label,
    bool? shuffle,
  }) async {
    try {
      await _enqueue(() async {
        _model.startContext(
          [for (final s in songs) _songOf(s)],
          start,
          shuffle: shuffle,
          label: label,
        );
        _loadedSongs = songs;
        await _loadFromModel();
      });
      _shuffleCtl.add(_model.shuffle);
      _broadcastState();
      await _startPlayback();
    } catch (e) {
      debugPrint('❌ Error playing: $e');
      if (!_armed && e is! PlayerInterruptedException) {
        await _settleFailedLoad();
      }
    }
  }

  /// [playSongAt] with the Spotify-style queue on.
  Future<void> _playPendingAt(int index) async {
    final songs = _pendingSongs;
    if (index < 0 || index >= songs.length) return;
    // Tapping another song of the list already playing only moves within the
    // playlist, as it did before the queue existed.
    if (_sourcesLoaded &&
        identical(songs, _loadedSongs) &&
        !_model.contextEdited &&
        _model.contextLength == songs.length) {
      final entry = _model.originalAt(index);
      try {
        final moved = await _enqueue(() async {
          final i = entry == null ? -1 : _loaded.indexOf(entry.uid);
          if (i < 0) return false;
          await _dropRecovery();
          await _player.seek(Duration.zero, index: i);
          return true;
        });
        if (moved) {
          await _startPlayback();
          return;
        }
      } catch (e) {
        debugPrint('❌ Error playing song at $index: $e');
      }
    }
    await _playContext(songs, index, label: _pendingLabel);
  }

  Future<void> _setQueueShuffle(bool on) => _run(() async {
    _model.setShuffle(on);
    _shuffleCtl.add(on);
    _emitSnapshot();
    await _applyDiff();
    _broadcastState();
  });

  /// Adds songs to the manual queue: at the front ([next]) or the back. If
  /// nothing is loaded they start playing instead. [label] names where they
  /// come from, for that case.
  Future<QueueAddResult> queueSongs(
    List<dynamic> songs, {
    required bool next,
    String? label,
  }) async {
    if (!_queueMode || songs.isEmpty) return QueueAddResult.ignored;
    if (!_sourcesLoaded) {
      await _playContext(songs, 0, label: label);
      return QueueAddResult.startedPlaying;
    }
    _model.enqueue([for (final s in songs) _songOf(s)], next: next);
    await _commit();
    return QueueAddResult.queued;
  }

  Future<QueueAddResult> queueSong(dynamic song, {required bool next}) =>
      queueSongs([song], next: next);

  /// Removes upcoming songs (queued by hand or from the context) by entry id.
  Future<void> removeFromQueue(Set<int> uids) async {
    if (_model.remove(uids)) await _commit();
  }

  /// Removes every song queued by hand. The context keeps playing.
  Future<void> clearManualQueue() {
    _model.clearManual();
    return _commit();
  }

  Future<void> moveManualEntry(int from, int to) {
    _model.moveManual(from, to);
    return _commit();
  }

  Future<void> moveUpcomingEntry(int from, int to) {
    _model.moveUpcoming(from, to);
    return _commit();
  }

  /// Puts the chosen songs at the very top of the manual queue.
  Future<void> moveToQueueTop(Set<int> uids) async {
    if (_model.moveToTop(uids)) await _commit();
  }

  /// Plays the queue entry [uid] now. If nothing is loaded in the player (a
  /// restored queue, or after a Discover song failed), the entry becomes the
  /// song playing and the player is loaded from the queue.
  Future<void> playQueueEntry(int uid) async {
    try {
      final moved = await _enqueue(() async {
        final i = _sourcesLoaded ? _loaded.indexOf(uid) : -1;
        if (i >= 0) {
          await _dropRecovery();
          await _player.seek(Duration.zero, index: i);
          return true;
        }
        return _loadEntryFromModel(uid);
      });
      if (moved) await _startPlayback();
    } catch (e) {
      debugPrint('❌ Error playing queue entry: $e');
      if (!_armed && e is! PlayerInterruptedException) {
        await _settleFailedLoad();
      }
    }
  }

  /// Makes [uid] the song playing in the model and builds the player's
  /// playlist from it. Returns false if that entry is not in the queue.
  Future<bool> _loadEntryFromModel(int uid) async {
    _model.onPlayed(uid);
    if (_model.current?.uid != uid) return false;
    _loadedSongs = null;
    _emitSnapshot();
    _persistManual();
    await _loadFromModel();
    return _sourcesLoaded;
  }

  /// With nothing loaded, starts the first song of the queue. Returns false
  /// if the queue is empty.
  Future<bool> _startFromQueue() async {
    final first = _model.current ?? _model.manual.firstOrNull;
    if (first == null) return false;
    await playQueueEntry(first.uid);
    return true;
  }

  /// Loads the saved manual queue (songs whose file is gone are dropped).
  /// Call before [restoreLastSong].
  Future<void> restoreManualQueue() async {
    if (!_queueMode) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kManualQueue);
      final all = PlayQueue.decodeSongs(raw);
      final songs = PlayQueue.decodeSongs(
        raw,
        keep: (s) => s.path != null && File(s.path!).existsSync(),
      );
      _model.restoreManual(songs);
      _emitSnapshot();
      if (songs.length != all.length) _persistManual();
    } catch (e) {
      debugPrint('❌ Error restoring the queue: $e');
    }
  }

  /// The setting was switched on: build the model from what is loaded.
  Future<void> _enterQueueMode() async {
    _model = PlayQueue();
    _loaded = [];
    _sourcesLoaded = false;
    _loadedSongs = null;
    final wasShuffled = _player.shuffleModeEnabled;
    final sequence = _player.sequence;
    final index = _player.currentIndex;
    final tags = [for (final source in sequence) source.tag];
    if (index != null &&
        sequence.isNotEmpty &&
        tags.every((tag) => tag is MediaItem)) {
      final order =
          wasShuffled && _player.shuffleIndices.length == sequence.length
          ? _player.shuffleIndices
          : [for (var i = 0; i < sequence.length; i++) i];
      _model.adopt(
        [for (final tag in tags) _songFromItem(tag as MediaItem)],
        order,
        index,
        shuffle: wasShuffled,
      );
      _loaded = [for (final e in _model.contextOriginal) e.uid];
      _sourcesLoaded = true;
    } else if (wasShuffled) {
      _model.setShuffle(true);
    }
    // From now on the model shuffles; the playlist is rewritten in its order.
    if (wasShuffled) await _player.setShuffleModeEnabled(false);
    _shuffleCtl.add(wasShuffled);
    _emitSnapshot();
    await _applyDiff();
    _broadcastState();
    _publishQueue();
  }

  /// The setting was switched off: drop the manual queue without touching the
  /// song playing, and hand the playlist back to just_audio.
  Future<void> _leaveQueueMode() async {
    _model.clearManual();
    if (_sourcesLoaded) await _applyDiff();
    final shuffled = _model.shuffle;
    // Publish what is really loaded, without the queued songs.
    if (_sourcesLoaded) {
      queue.add([for (final e in _playableOrder()) _mediaItemOf(e)]);
    }
    _model = PlayQueue();
    _loaded = [];
    _sourcesLoaded = false;
    _loadedSongs = null;
    _pendingSongs = const [];
    _publishTimer?.cancel();
    _songs = [];
    _sourceMatchesQueue = false;
    SharedPreferences.getInstance().then((p) => p.remove(_kManualQueue));
    _emitSnapshot();
    if (shuffled) {
      await _player.shuffle();
      await _player.setShuffleModeEnabled(true);
    } else {
      _shuffleCtl.add(false);
    }
    _broadcastState();
  }

  // ---------------------------------------------------------------------------
  // End of a song
  //
  // just_audio can't pause at the end of an item. So with repeat off the player
  // is left to move on by itself, and is at once paused and sent back to the
  // start of the song that ended. The last song of the list just completes.
  // [stopsAfterSong] says when.
  // ---------------------------------------------------------------------------

  /// Whether a song ending now can have been played to its end.
  bool get _canEnd =>
      _live && _armed && !_recovering && !_stopping && _player.playing;

  void _onDiscontinuity(PositionDiscontinuity change) {
    if (change.reason != PositionDiscontinuityReason.autoAdvance) return;
    final from = change.previousEvent.currentIndex;
    final to = change.event.currentIndex;
    // An edit of the playlist can look like a move to another song, with the
    // index unchanged. A skip made while another is still under way can look
    // like the player moving on by itself.
    if (from == null || to == null || from == to) return;
    if (!_canEnd || _sinceChosen.elapsed < const Duration(seconds: 1)) return;
    final sequence = _player.sequence;
    if (from >= sequence.length || to >= sequence.length) return;
    final nextUid = switch (sequence[to].tag) {
      MediaItem(:final extras) => extras?[_kUidExtra] as int?,
      _ => null,
    };
    if (!stopsAfterSong(
      _player.loopMode,
      queued: _queueMode ? _model.manual : const [],
      nextUid: nextUid,
    )) {
      return;
    }
    unawaited(_stopAfter(sequence[from]));
  }

  void _onProcessingState(ProcessingState state) {
    if (state != ProcessingState.completed || !_canEnd) return;
    final ended = _currentSource;
    if (ended == null || !stopsAfterSong(_player.loopMode)) return;
    unawaited(_stopAfter(ended));
  }

  /// Pauses, at the start of [ended], which stays the current song.
  Future<void> _stopAfter(IndexedAudioSource ended) async {
    final gen = ++_endGen;
    _stopping = true;
    _playIntent = false;
    try {
      await _player.pause();
      // After any queue edit under way, which may move the song.
      await _enqueue(() async {
        final index = _player.sequence.indexOf(ended);
        if (gen != _endGen || index < 0) return;
        await _player.seek(Duration.zero, index: index);
      });
    } catch (e) {
      debugPrint('❌ Stopping after the song failed: $e');
    }
    if (gen != _endGen) return;
    _stopping = false;
    unawaited(_updateMediaItemForIndex(_player.currentIndex));
    unawaited(_run(_syncTask));
    _broadcastState();
    _saveLastSong();
  }

  /// Another song was chosen, or playback was stopped.
  void _cancelStopping() {
    _endGen++;
    _stopping = false;
  }

  // ---------------------------------------------------------------------------
  // Recovery
  //
  // A fatal player error (a dead stream link, the network gone) or a stall
  // reloads the current source where it was, while the person still wants to
  // hear it. [RecoveryPolicy] says when and how often; pausing, stopping,
  // changing song, losing audio focus or the output calls it off.
  // ---------------------------------------------------------------------------

  IndexedAudioSource? get _currentSource {
    final index = _player.currentIndex;
    final sequence = _player.sequence;
    return index != null && index >= 0 && index < sequence.length
        ? sequence[index]
        : null;
  }

  static bool _isLocal(AudioSource? source) =>
      source is UriAudioSource && source.uri.isScheme('file');

  /// Publishes [reconnectingStream] when it changes.
  void _updateReconnecting() {
    final source = _currentSource;
    final tag = source?.tag;
    final value = _notice.update(
      source: source,
      stream: !_isLocal(source),
      // While songs are being swapped the loaded source is not the one shown.
      wanted:
          _live &&
          _playIntent &&
          (_player.playing || _recovering) &&
          tag is MediaItem &&
          tag.id == mediaItem.value?.id,
      armed: _armed,
      recovering: _recovering,
      state: _player.processingState,
    );
    if (value == _reconnecting) return;
    _reconnecting = value;
    _reconnectingCtl.add(value);
  }

  /// Remembers how far the current source got: after a failure the player's
  /// own position can be old.
  void _trackPosition() {
    // Frozen during a reload, whose player events don't say where we were.
    if (_recovering) return;
    final source = _currentSource;
    if (source == null) return;
    if (!identical(source, _keptSource)) {
      _keptSource = source;
      _keptPosition = Duration.zero;
    }
    if (_player.processingState == ProcessingState.ready) {
      _keptPosition = _player.position;
    }
  }

  /// The position to show, save and seek from.
  Duration get _resumePosition {
    final broken =
        _recovering || _player.processingState == ProcessingState.idle;
    return broken && identical(_currentSource, _keptSource)
        ? _keptPosition
        : _player.position;
  }

  /// Puts a stopped player back where the current source got to. Only while
  /// not playing: an idle player that is "playing" loads on any seek.
  Future<void> _seekToKept() async {
    if (_player.playing || !identical(_currentSource, _keptSource)) return;
    await _player.seek(_keptPosition, index: _player.currentIndex);
  }

  /// play(), ending any hold on the published state once the player itself
  /// says it is playing.
  Future<void> _play() {
    if (_player.sequence.isNotEmpty) _live = true;
    final done = _player.play(); // sets `playing` before it first waits
    // Unless the new source has already failed and a reload is on its way.
    if (_retryTimer == null && !_attempting) _recovering = false;
    _broadcastState();
    return done;
  }

  /// Carries on after an interruption.
  Future<void> _resume() async {
    if (_player.processingState == ProcessingState.idle) await _seekToKept();
    if (_playIntent && !_focusElsewhere) await _play();
  }

  bool get _canRecover =>
      _armed &&
      _live &&
      _playIntent &&
      !_focusElsewhere &&
      (_player.playing || _recovering) &&
      _player.sequence.isNotEmpty;

  /// Once a second: spots a stall, or an idle player no error was heard from.
  void _watch() {
    _trackPosition();
    // Long buffering sends no events: time alone turns the notice on.
    _updateReconnecting();
    final state = _player.processingState;
    final expected =
        !_recovering &&
        _canRecover &&
        state != ProcessingState.completed;
    _idleTicks = expected && state == ProcessingState.idle ? _idleTicks + 1 : 0;
    final stalled = _policy.tick(
      expected: expected,
      ready: state == ProcessingState.ready,
      position: _player.position,
    );
    if (!stalled && _idleTicks < 3) return;
    debugPrint('⚠️ Playback stalled (${state.name})');
    _idleTicks = 0;
    _onFailure();
  }

  void _onFailure() {
    if (!_canRecover || _attempting || _retryTimer != null) return;
    _trackPosition();
    final local = _isLocal(_currentSource);
    final delay = _policy.onFailure(local: local);
    if (delay == null) {
      unawaited(_giveUp());
      return;
    }
    _recovering = true;
    final gen = _recoveryGen;
    debugPrint(
      '🔁 Reload ${_policy.attempts} in ${delay.inMilliseconds} ms, '
      'from ${_keptPosition.inSeconds} s',
    );
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(_reload(gen));
    });
    _broadcastState();
  }

  /// Loads the current source again at the kept position and plays it.
  Future<void> _reload(int gen) async {
    // Called off (someone else has the player now), or no longer wanted.
    bool stale() {
      if (gen != _recoveryGen) return true;
      if (_canRecover) return false;
      _endRecovery();
      _broadcastState();
      return true;
    }

    if (stale()) return;
    _attempting = true;
    try {
      // Drops the failed or stuck native player. Also leaves `playing` false,
      // so the seek doesn't start a load of its own.
      await _player.stop();
      if (stale()) return;
      final position = _keptPosition;
      await _seekToKept();
      if (stale()) return;
      await _player.load().timeout(_kReloadTimeout);
      if (stale()) return;
      if (_keptPosition != position) {
        // Sought while it loaded.
        await _player.seek(_keptPosition);
        if (stale()) return;
      }
      _attempting = false;
      debugPrint('✅ Reloaded');
      unawaited(
        _play().catchError((Object e) {
          debugPrint('❌ Playback stopped: $e');
        }),
      );
    } catch (e) {
      if (stale()) return;
      debugPrint('⚠️ Reload failed: $e');
      _attempting = false;
      _onFailure();
    }
  }

  /// Calls off any reload. True if there was one. With [hold] the published
  /// state stays "playing" until the caller has started the player again, so
  /// the service doesn't leave the foreground in between.
  bool _endRecovery({bool hold = false}) {
    final was = _recovering;
    _recoveryGen++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _attempting = false;
    _recovering = hold && was && _playIntent;
    return was;
  }

  /// Before another song is chosen: ends recovery, and stops a reload that
  /// would otherwise swallow the seek or load.
  Future<bool> _dropRecovery() async {
    _cancelStopping();
    _sinceChosen.reset();
    final dropped = _endRecovery(hold: true);
    _policy.reset();
    if (dropped) await _player.stop();
    return dropped;
  }

  /// A skip, which by itself doesn't start a player recovery had stopped.
  Future<void> _changeSong(Future<void> Function() move) async {
    final dropped = await _dropRecovery();
    try {
      await move();
      // Nowhere to skip to: carry on where this song got to.
      if (dropped) await _seekToKept();
    } finally {
      if (dropped) {
        if (_playIntent) {
          unawaited(
            _play().catchError((Object e) {
              debugPrint('❌ Playback stopped: $e');
            }),
          );
        } else {
          _recovering = false;
          _broadcastState();
        }
      }
    }
  }

  /// Ends recovery paused, keeping the session and the position.
  Future<void> _settle() async {
    _endRecovery();
    final gen = _recoveryGen;
    try {
      await _player.stop();
      if (gen == _recoveryGen) await _seekToKept();
    } catch (e) {
      debugPrint('❌ Stopping the reload failed: $e');
    }
    _broadcastState();
  }

  /// The budget is spent: paused, until Play is pressed again.
  Future<void> _giveUp() async {
    debugPrint('❌ Giving up after ${_policy.attempts} reloads');
    _playIntent = false;
    await _settle();
    _saveLastSong();
  }

  /// A new source failed to load: paused, and left to whoever asked for it.
  Future<void> _settleFailedLoad() async {
    _playIntent = false;
    _endRecovery();
    try {
      await _player.pause();
    } catch (e) {
      // Must not replace the load error the caller is about to get.
      debugPrint('❌ Pausing after a failed load: $e');
    }
    _broadcastState();
  }
}
