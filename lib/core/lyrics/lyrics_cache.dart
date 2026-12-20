// What the lyrics lookup has learned, kept in `lyrics-cache.json` in the app's
// support folder: found lyrics, the songs that have none, the user's own picks
// and each song's timing offset.
//
// Songs are keyed by [LyricsQuery.key], not by file path. The same song in two
// folders, a renamed file and a Discover preview played again all share one
// entry, which a path would split apart. The cost is that two different
// recordings with the same artist, title and length share an entry too; that
// is rare enough to accept and the user can override it.
//
// A port of the desktop app's `src/lyrics/cache.rs`.

import 'dart:convert';
import 'dart:io';

import 'lyrics_model.dart';

/// Bump when the meaning of an entry changes; an older file is then ignored.
const int lyricsCacheVersion = 1;

/// A song with no lyrics is looked up again after this long, since the
/// services keep gaining lyrics.
const int notFoundTtlSeconds = 24 * 60 * 60;

/// The oldest entries the user did not choose go first beyond this many.
const int maxCacheEntries = 3000;

/// What was settled for a song. A lookup that failed is never stored.
sealed class StoredLyrics {
  const StoredLyrics();

  /// Null for an outcome that must not be remembered (a failed lookup).
  static StoredLyrics? fromOutcome(LyricsOutcome outcome) => switch (outcome) {
    LyricsFound(:final lyrics) => StoredFound(lyrics),
    LyricsInstrumental() => const StoredInstrumental(),
    LyricsNotFound() => const StoredNotFound(),
    LyricsUnavailable() => null,
  };

  LyricsOutcome toOutcome() => switch (this) {
    StoredFound(:final lyrics) => LyricsFound(lyrics),
    StoredInstrumental() => const LyricsInstrumental(),
    StoredNotFound() => const LyricsNotFound(),
  };

  Map<String, Object?> toJson() => switch (this) {
    StoredFound(:final lyrics) => {'kind': 'found', 'lyrics': lyrics.toJson()},
    StoredInstrumental() => {'kind': 'instrumental'},
    StoredNotFound() => {'kind': 'notFound'},
  };

  static StoredLyrics? fromJson(Object? json) {
    if (json is! Map) return null;
    switch (json['kind']) {
      case 'found':
        final lyrics = Lyrics.fromJson(json['lyrics']);
        return lyrics == null ? null : StoredFound(lyrics);
      case 'instrumental':
        return const StoredInstrumental();
      case 'notFound':
        return const StoredNotFound();
    }
    return null;
  }
}

class StoredFound extends StoredLyrics {
  const StoredFound(this.lyrics);

  final Lyrics lyrics;

  @override
  bool operator ==(Object other) =>
      other is StoredFound && other.lyrics == lyrics;

  @override
  int get hashCode => lyrics.hashCode;
}

class StoredInstrumental extends StoredLyrics {
  const StoredInstrumental();
}

class StoredNotFound extends StoredLyrics {
  const StoredNotFound();
}

class LyricsCacheEntry {
  const LyricsCacheEntry({
    required this.at,
    required this.pinned,
    required this.result,
  });

  /// When it was stored, in seconds since the Unix epoch.
  final int at;

  /// Chosen by the user. Wins over every source and never expires.
  final bool pinned;
  final StoredLyrics result;

  /// Found lyrics and instrumentals are good indefinitely; a miss only for
  /// [notFoundTtlSeconds] unless the user chose it.
  bool isFresh(int now) =>
      pinned ||
      result is! StoredNotFound ||
      (now - at < notFoundTtlSeconds);

  Map<String, Object?> toJson() => {
    'at': at,
    'pinned': pinned,
    'result': result.toJson(),
  };

  static LyricsCacheEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['at'];
    final pinned = json['pinned'] ?? false;
    final result = StoredLyrics.fromJson(json['result']);
    if (at is! int || pinned is! bool || result == null) return null;
    return LyricsCacheEntry(at: at, pinned: pinned, result: result);
  }
}

/// The cache in memory, written to [file] after every change (when there is
/// one). Reads are synchronous; writes are queued so they never interleave.
class LyricsCache {
  LyricsCache._(this._file);

  /// A cache that is never written to disk.
  LyricsCache.inMemory() : _file = null;

  final File? _file;
  final Map<String, LyricsCacheEntry> _entries = {};
  final Map<String, int> _offsets = {};
  Future<void> _writing = Future.value();

  int get length => _entries.length;

  /// Reads the cache at [file]. An unreadable, corrupt or other-version file
  /// yields an empty cache.
  static Future<LyricsCache> load(File file) async {
    final cache = LyricsCache._(file);
    try {
      final decoded = jsonDecode(utf8.decode(await file.readAsBytes()));
      if (decoded is Map && decoded['version'] == lyricsCacheVersion) {
        final entries = decoded['entries'];
        if (entries is Map) {
          for (final MapEntry(:key, :value) in entries.entries) {
            final entry = LyricsCacheEntry.fromJson(value);
            if (key is String && entry != null) cache._entries[key] = entry;
          }
        }
        final offsets = decoded['offsets'];
        if (offsets is Map) {
          for (final MapEntry(:key, :value) in offsets.entries) {
            if (key is String && value is int && value != 0) {
              cache._offsets[key] = value;
            }
          }
        }
      }
    } catch (_) {
      // Missing, unreadable or corrupt: start empty.
      cache._entries.clear();
      cache._offsets.clear();
    }
    return cache;
  }

  /// The entry for [key], unless it has expired.
  LyricsCacheEntry? get(String key, int now) {
    final entry = _entries[key];
    return entry != null && entry.isFresh(now) ? entry : null;
  }

  void put(String key, StoredLyrics result, {required bool pinned, required int now}) {
    // Re-inserting moves the key to the end, which keeps eviction order simple.
    _entries.remove(key);
    _entries[key] = LyricsCacheEntry(at: now, pinned: pinned, result: result);
    _evict();
    _save();
  }

  /// Forgets what is known about the song, including the user's choice.
  void remove(String key) {
    if (_entries.remove(key) != null) _save();
  }

  int offset(String key) => _offsets[key] ?? 0;

  void setOffset(String key, int milliseconds) {
    if (milliseconds == 0) {
      _offsets.remove(key);
    } else {
      _offsets[key] = milliseconds;
    }
    _save();
  }

  /// Completes when every queued write has finished.
  Future<void> flush() => _writing;

  void _evict() {
    while (_entries.length > maxCacheEntries) {
      String? oldestKey;
      int? oldestAt;
      for (final MapEntry(:key, :value) in _entries.entries) {
        if (value.pinned) continue;
        if (oldestAt == null || value.at < oldestAt) {
          oldestKey = key;
          oldestAt = value.at;
        }
      }
      if (oldestKey == null) break;
      _entries.remove(oldestKey);
    }
  }

  /// Best effort: lyrics are re-fetchable, so a failed write is not an error
  /// worth showing.
  void _save() {
    final file = _file;
    if (file == null) return;
    final bytes = utf8.encode(
      jsonEncode({
        'version': lyricsCacheVersion,
        'entries': {
          for (final entry in _entries.entries) entry.key: entry.value.toJson(),
        },
        'offsets': _offsets,
      }),
    );
    _writing = _writing.then((_) => _writeAtomically(file, bytes)).catchError((
      Object _,
    ) {
      // Ignored: see above.
    });
  }
}

/// Writes [bytes] to a temporary file and renames it over [file], so a crash
/// mid-write never leaves a half-written cache.
Future<void> _writeAtomically(File file, List<int> bytes) async {
  final temporary = File('${file.path}.tmp');
  try {
    await file.parent.create(recursive: true);
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
  } catch (_) {
    try {
      if (await temporary.exists()) await temporary.delete();
    } catch (_) {
      // Nothing more to do.
    }
  }
}
