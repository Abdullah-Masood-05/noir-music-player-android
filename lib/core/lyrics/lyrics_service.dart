// Lyrics for the playing song: from what the user chose, from a file next to
// the song, from its tags, from what an earlier lookup cached, or from LRCLIB
// and YouTube Music. Everything here is asynchronous and off the UI thread's
// critical path; callers guard against a stale result with their own request
// counter and may set a [LyricsCancel] to stop a lookup early.
//
// A port of the desktop app's `src/lyrics/mod.rs`.

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../services/youtube_search.dart';
import 'clean.dart';
import 'embedded_lyrics.dart';
import 'lrc.dart';
import 'lrclib.dart';
import 'lyrics_cache.dart';
import 'lyrics_model.dart';
import 'youtube_lyrics.dart';

/// Lyrics files are small; anything bigger is not one.
const int maxLyricsFileBytes = 1024 * 1024;

/// The manual search could not reach LRCLIB.
class LyricsSearchException implements Exception {
  const LyricsSearchException();

  @override
  String toString() => 'Could not reach LRCLIB';
}

class LyricsService {
  LyricsService({
    required http.Client client,
    required Future<LyricsCache> Function() loadCache,
    Future<String> Function()? appVersion,
    YouTubeSearch? youtubeSearch,
    Future<String?> Function(String path)? embeddedReader,
    int Function()? clock,
  }) : _client = client,
       _loadCache = loadCache,
       _youtube = youtubeSearch ?? YouTubeSearch(client),
       _embeddedReader = embeddedReader ?? readEmbeddedLyrics,
       _appVersion = appVersion ?? _devVersion,
       _clock = clock ?? _systemClock;

  final http.Client _client;
  final Future<LyricsCache> Function() _loadCache;
  final YouTubeSearch _youtube;
  final Future<String?> Function(String path) _embeddedReader;
  final int Function() _clock;
  final Future<String> Function() _appVersion;
  Future<LyricsCache>? _cache;
  Future<String>? _agent;

  static Future<String> _devVersion() async => 'dev';

  static int _systemClock() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Future<LyricsCache> get _theCache => _cache ??= _loadCache();

  /// LRCLIB's User-Agent: the app and its version, with where to find it.
  Future<String> get _userAgent =>
      _agent ??= _appVersion().then(lrclibUserAgent);

  /// Finds lyrics for [query]. In order: the user's own choice, a `.lrc` or
  /// `.txt` next to the file, the file's tags, the cache and, if [online],
  /// LRCLIB and then YouTube Music. Stops early when [cancel] is set.
  Future<LyricsOutcome> resolve(
    LyricsQuery query, {
    required bool online,
    LyricsCancel? cancel,
  }) async {
    final token = cancel ?? LyricsCancel();
    final cache = await _theCache;
    final key = query.key;
    final now = _clock();

    final cached = cache.get(key, now);
    if (cached != null && cached.pinned) return cached.result.toOutcome();

    final sidecar = await _readSidecar(query.path);
    if (sidecar != null) return LyricsFound(sidecar);
    final embedded = await _readEmbedded(query.path);
    if (embedded != null) return LyricsFound(embedded);

    if (cached != null) return cached.result.toOutcome();
    if (!online) {
      // Nothing was asked, so nothing is learned: not cached.
      return const LyricsNotFound();
    }

    final (outcome, keep) = await _lookupOnline(
      query,
      token,
      await _userAgent,
    );
    if (token.cancelled) return const LyricsUnavailable();
    if (keep) {
      final stored = StoredLyrics.fromOutcome(outcome);
      if (stored != null) cache.put(key, stored, pinned: false, now: now);
    }
    return outcome;
  }

  /// LRCLIB, then YouTube Music for synced lyrics, then LRCLIB's plain text.
  /// Also says whether the outcome may be cached: only when every source that
  /// was asked answered, so a network error or a rate limit is never
  /// remembered as "no lyrics", and plain lyrics found while a source was down
  /// do not keep better ones from turning up later.
  Future<(LyricsOutcome, bool)> _lookupOnline(
    LyricsQuery query,
    LyricsCancel cancel,
    String userAgent,
  ) async {
    final candidates = candidatesOf(query);
    final budget = RequestBudget();
    var degraded = false;
    Lyrics? plain;

    final lrclib = await lrclibLookup(
      client: _client,
      userAgent: userAgent,
      query: query,
      candidates: candidates,
      budget: budget,
      cancel: cancel,
    );
    switch (lrclib) {
      case FetchHit(:final value):
        switch (value) {
          case LrclibSynced(:final lyrics):
            return (LyricsFound(lyrics), true);
          case LrclibInstrumental():
            return (const LyricsInstrumental(), true);
          case LrclibPlain(:final lyrics):
            plain = lyrics;
        }
      case FetchMiss():
        break;
      case FetchFailed():
        degraded = true;
    }
    if (cancel.cancelled) return (const LyricsUnavailable(), false);

    final youtube = await ytLookup(
      client: _client,
      search: _youtube,
      query: query,
      candidates: candidates,
      budget: budget,
      cancel: cancel,
    );
    switch (youtube) {
      case FetchHit(:final value):
        return (LyricsFound(value), true);
      case FetchMiss():
        break;
      case FetchFailed():
        degraded = true;
    }

    if (plain != null) return (LyricsFound(plain), !degraded);
    if (degraded) return (const LyricsUnavailable(), false);
    return (const LyricsNotFound(), true);
  }

  /// How the song's tags read as lookups, best first.
  static List<Cleaned> candidatesOf(LyricsQuery query) =>
      candidates(query.title, query.artist);

  // -------------------------------------------------------------------------
  // Files

  /// The lyrics file next to the song: `name.lrc`, else `name.txt`, matching
  /// the extension in any case. Anything that cannot be read (Android's scoped
  /// storage may deny the folder) is skipped silently.
  Future<Lyrics?> _readSidecar(String? songPath) async {
    if (songPath == null || songPath.isEmpty) return null;
    try {
      final slash = _lastSeparator(songPath);
      if (slash < 0) return null;
      final folder = songPath.substring(0, slash);
      final stem = _stem(songPath.substring(slash + 1));
      final siblings = <({File file, String extension})>[];
      await for (final entity in Directory(folder).list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.substring(_lastSeparator(entity.path) + 1);
        if (_stem(name) != stem) continue;
        final dot = name.lastIndexOf('.');
        if (dot <= 0) continue;
        siblings.add((
          file: entity,
          extension: name.substring(dot + 1).toLowerCase(),
        ));
      }
      for (final (extension, source) in const [
        ('lrc', LyricsSource.localLrc),
        ('txt', LyricsSource.localTxt),
      ]) {
        final match = siblings.where((s) => s.extension == extension);
        if (match.isEmpty) continue;
        final text = await _readTextFile(match.first.file);
        final lyrics = text == null ? null : _fromText(text, source);
        if (lyrics != null) return lyrics;
      }
    } catch (_) {
      // Unreadable folder: there is simply no sidecar.
    }
    return null;
  }

  static int _lastSeparator(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf(r'\');
    return slash > backslash ? slash : backslash;
  }

  /// The file name without its extension.
  static String _stem(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  Future<String?> _readTextFile(File file) async {
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size > maxLyricsFileBytes) {
        return null;
      }
      return utf8.decode(await file.readAsBytes(), allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  Future<Lyrics?> _readEmbedded(String? songPath) async {
    if (songPath == null || songPath.isEmpty) return null;
    try {
      final text = await _embeddedReader(songPath);
      return text == null ? null : _fromText(text, LyricsSource.embedded);
    } catch (_) {
      return null;
    }
  }

  /// Text that may or may not be LRC, as lyrics. Null when it is empty.
  static Lyrics? _fromText(String text, LyricsSource source) {
    final parsed = parseLrc(text);
    if (parsed.lines.isEmpty) return null;
    return Lyrics(lines: parsed.lines, synced: parsed.synced, source: source);
  }

  // -------------------------------------------------------------------------
  // What the user can do about it

  /// Searches LRCLIB for what the user typed. Always asks, whatever the
  /// "Online lyrics" setting says: the user just asked. Throws
  /// [LyricsSearchException] when LRCLIB cannot be reached.
  Future<List<LyricsCandidate>> search(
    String text, {
    LyricsCancel? cancel,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final result = await lrclibSearch(
      client: _client,
      userAgent: await _userAgent,
      text: trimmed,
      cancel: cancel ?? LyricsCancel(),
    );
    return switch (result) {
      FetchHit(:final value) => value,
      FetchMiss() => const [],
      FetchFailed() => throw const LyricsSearchException(),
    };
  }

  /// Remembers [candidate] as the lyrics of the song, over every source.
  Future<void> chooseCandidate(
    LyricsQuery query,
    LyricsCandidate candidate,
  ) async {
    final stored = StoredLyrics.fromOutcome(candidate.outcome);
    if (stored == null) return;
    (await _theCache).put(query.key, stored, pinned: true, now: _clock());
  }

  /// Remembers that the song has no lyrics, whatever the sources say.
  Future<void> markNoLyrics(LyricsQuery query) async {
    (await _theCache).put(
      query.key,
      const StoredNotFound(),
      pinned: true,
      now: _clock(),
    );
  }

  /// Forgets the cached result and the user's choice for the song.
  Future<void> forget(LyricsQuery query) async {
    (await _theCache).remove(query.key);
  }

  /// The song's saved timing offset, in milliseconds.
  Future<int> offsetFor(LyricsQuery query) async =>
      (await _theCache).offset(query.key);

  Future<void> saveOffset(LyricsQuery query, int milliseconds) async {
    (await _theCache).setOffset(
      query.key,
      milliseconds.clamp(-maxLyricsOffsetMs, maxLyricsOffsetMs).toInt(),
    );
  }

  /// Completes when everything cached so far has been written to disk.
  Future<void> flush() async => (await _theCache).flush();
}
