// LRCLIB (https://lrclib.net): a free, open lyrics database that serves synced
// (LRC) and plain lyrics. Asked politely: a descriptive User-Agent, one
// request at a time and a stop at the first sign of a rate limit.
//
// A port of the desktop app's `src/lyrics/lrclib.rs`.

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'clean.dart';
import 'lrc.dart';
import 'lyrics_http.dart';
import 'lyrics_model.dart';

const String lrclibBase = 'https://lrclib.net';

/// Where the app is, for LRCLIB's User-Agent.
const String lyricsRepositoryUrl =
    'https://github.com/Abdullah-Masood-05/noir-music-player-android';

/// "NoirPlayer/2.5.1 (https://github.com/...)", as LRCLIB asks.
String lrclibUserAgent(String appVersion) =>
    'NoirPlayer/$appVersion ($lyricsRepositoryUrl)';

/// How far a record's length may differ from the song's and still be it.
const Duration lrclibDurationTolerance = Duration(seconds: 2);

/// How many matches the manual search lists.
const int maxLyricsCandidates = 8;

/// What a record has to offer.
sealed class LrclibFound {
  const LrclibFound();
}

class LrclibSynced extends LrclibFound {
  const LrclibSynced(this.lyrics);

  final Lyrics lyrics;
}

class LrclibPlain extends LrclibFound {
  const LrclibPlain(this.lyrics);

  final Lyrics lyrics;
}

class LrclibInstrumental extends LrclibFound {
  const LrclibInstrumental();
}

String? _text(String? field) {
  final trimmed = field?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// One song as LRCLIB describes it. Every field is optional: a record with a
/// missing field is still read as far as it goes.
class LrclibRecord {
  const LrclibRecord({
    this.trackName,
    this.artistName,
    this.duration,
    this.instrumental,
    this.plainLyrics,
    this.syncedLyrics,
  });

  final String? trackName;
  final String? artistName;
  final double? duration;
  final bool? instrumental;
  final String? plainLyrics;
  final String? syncedLyrics;

  /// A record from decoded JSON, or null when it is not an object or a field
  /// has the wrong type (like `"duration": "x"`).
  static LrclibRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    String? string(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is String) return value;
      throw const FormatException('wrong type');
    }

    try {
      final duration = json['duration'];
      final instrumental = json['instrumental'];
      if (duration != null && duration is! num) return null;
      if (instrumental != null && instrumental is! bool) return null;
      return LrclibRecord(
        trackName: string('trackName'),
        artistName: string('artistName'),
        duration: (duration as num?)?.toDouble(),
        instrumental: instrumental as bool?,
        plainLyrics: string('plainLyrics'),
        syncedLyrics: string('syncedLyrics'),
      );
    } on FormatException {
      return null;
    }
  }

  String get title => _text(trackName) ?? '';

  String get artist => _text(artistName) ?? '';

  Duration? get length {
    final seconds = duration;
    if (seconds == null || !seconds.isFinite || seconds < 0) return null;
    return Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round());
  }

  /// Synced lyrics when the record has them and they read as LRC, else the
  /// plain text, else nothing.
  LrclibFound? get found {
    if (instrumental == true) return const LrclibInstrumental();
    final synced = _text(syncedLyrics);
    if (synced != null) {
      final parsed = parseLrc(synced);
      if (parsed.synced && parsed.lines.isNotEmpty) {
        return LrclibSynced(
          Lyrics(
            lines: parsed.lines,
            synced: true,
            source: LyricsSource.lrclib,
          ),
        );
      }
    }
    final plain = _text(plainLyrics);
    if (plain == null) return null;
    final lines = plainLines(const LineSplitter().convert(plain));
    if (lines.isEmpty) return null;
    return LrclibPlain(
      Lyrics(lines: lines, synced: false, source: LyricsSource.lrclib),
    );
  }

  bool durationMatches(Duration wanted) {
    final got = length;
    if (got == null) return false;
    return (got - wanted).abs() <= lrclibDurationTolerance;
  }

  /// A line for the manual search list.
  LyricsCandidate? get candidate {
    final result = found;
    if (result == null) return null;
    final bool synced;
    final LyricsOutcome outcome;
    switch (result) {
      case LrclibSynced(:final lyrics):
        synced = true;
        outcome = LyricsFound(lyrics);
      case LrclibPlain(:final lyrics):
        synced = false;
        outcome = LyricsFound(lyrics);
      case LrclibInstrumental():
        synced = false;
        outcome = const LyricsInstrumental();
    }
    return LyricsCandidate(
      artist: artist,
      title: title,
      duration: length,
      synced: synced,
      outcome: outcome,
    );
  }
}

Object? _decode(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return const _Undecodable();
  }
}

class _Undecodable {
  const _Undecodable();
}

/// `/api/get`: 200 is a record, 404 (`{"name":"TrackNotFound",...}`) is a
/// clean miss, and anything else, 429 and 5xx included, is a failure.
Fetch<LrclibRecord> parseLrclibGet(int status, String body) {
  switch (status) {
    case 200:
      final decoded = _decode(body);
      final record = decoded is Map ? LrclibRecord.fromJson(decoded) : null;
      return record == null
          ? const FetchFailed()
          : FetchHit(record);
    case 404:
      return const FetchMiss();
    default:
      return const FetchFailed();
  }
}

/// `/api/search`: 200 is an array of records, possibly empty.
Fetch<List<LrclibRecord>> parseLrclibSearch(int status, String body) {
  switch (status) {
    case 200:
      final decoded = _decode(body);
      if (decoded is! List) return const FetchFailed();
      final records = [
        for (final item in decoded)
          if (LrclibRecord.fromJson(item) case final record?) record,
      ];
      return records.isEmpty ? const FetchMiss() : FetchHit(records);
    case 404:
      return const FetchMiss();
    default:
      return const FetchFailed();
  }
}

/// The best record for a song, or null. Its length must be within two
/// seconds; after that synced lyrics beat plain, an exact title beats a
/// similar one and a matching artist beats a mismatch. A merely similar title
/// is only accepted together with a similar artist.
LrclibRecord? chooseLrclibRecord(
  List<LrclibRecord> records,
  List<Cleaned> wanted,
  Duration duration,
) {
  int? bestScore;
  LrclibRecord? best;
  for (final record in records) {
    if (!record.durationMatches(duration)) continue;
    final found = record.found;
    if (found == null) continue;
    final base = matchScore(record.title, record.artist, wanted);
    if (base == null) continue;
    final score = found is LrclibSynced ? base + 100 : base;
    if (bestScore == null || score > bestScore) {
      bestScore = score;
      best = record;
    }
  }
  return best;
}

/// Percent-encodes everything except the unreserved characters, like the
/// desktop app's URL builder, so a space is `%20` and a bracket `%28`.
String lrclibEncode(String value) {
  final out = StringBuffer();
  for (final byte in utf8.encode(value)) {
    final unreserved =
        (byte >= 0x30 && byte <= 0x39) ||
        (byte >= 0x41 && byte <= 0x5a) ||
        (byte >= 0x61 && byte <= 0x7a) ||
        byte == 0x2d ||
        byte == 0x5f ||
        byte == 0x2e ||
        byte == 0x7e;
    if (unreserved) {
      out.writeCharCode(byte);
    } else {
      out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

String lrclibGetUrl(String artist, String title, String? album, int seconds) {
  final url = StringBuffer(
    '$lrclibBase/api/get?artist_name=${lrclibEncode(artist)}'
    '&track_name=${lrclibEncode(title)}',
  );
  if (album != null) url.write('&album_name=${lrclibEncode(album)}');
  url.write('&duration=$seconds');
  return url.toString();
}

String lrclibSearchUrl(List<(String, String)> params) {
  final query = [
    for (final (key, value) in params) '$key=${lrclibEncode(value)}',
  ];
  return '$lrclibBase/api/search?${query.join('&')}';
}

/// Placeholder and empty albums are left out; they only make `/api/get` miss.
String? lrclibAlbumParam(String album) {
  final trimmed = album.trim();
  if (trimmed.isEmpty ||
      trimmed.toLowerCase() == 'unknown album' ||
      trimmed.toLowerCase() == '<unknown>') {
    return null;
  }
  return trimmed;
}

/// What a fuzzy search is asked for: the loosest reading of the song. With no
/// artist and an "A - B" title of unknown order, the words go in `q`.
List<(String, String)> lrclibSearchParams(List<Cleaned> candidates) {
  if (candidates.length > 1) {
    final first = candidates.first;
    final words = [first.artist ?? '', first.title].join(' ').trim();
    return [('q', words)];
  }
  final loose = candidates.first.loose();
  final artist = loose.artist;
  return artist == null
      ? [('track_name', loose.title)]
      : [('track_name', loose.title), ('artist_name', artist)];
}

/// The records that have lyrics, as list entries. LRCLIB often holds a dozen
/// copies of one song, so entries that would look the same are listed once.
List<LyricsCandidate> lrclibCandidates(List<LrclibRecord> records) {
  final seen = <String>{};
  final out = <LyricsCandidate>[];
  for (final record in records) {
    final candidate = record.candidate;
    if (candidate == null) continue;
    final look =
        '${normalize(candidate.artist)}\u0000${normalize(candidate.title)}'
        '\u0000${candidate.duration?.inSeconds}\u0000${candidate.badge}';
    if (!seen.add(look)) continue;
    out.add(candidate);
    if (out.length == maxLyricsCandidates) break;
  }
  return out;
}

Future<HttpReply?> _get(http.Client client, String url, String userAgent) {
  final request = http.Request('GET', Uri.parse(url))
    ..headers['user-agent'] = userAgent;
  return sendLyricsRequest(client, request);
}

/// Looks the song up on LRCLIB: an exact `/api/get` first, then a search. At
/// most two requests, and the first rate limit or error ends it.
Future<Fetch<LrclibFound>> lrclibLookup({
  required http.Client client,
  required String userAgent,
  required LyricsQuery query,
  required List<Cleaned> candidates,
  required RequestBudget budget,
  required LyricsCancel cancel,
}) async {
  final seconds =
      (query.duration.inMicroseconds / Duration.microsecondsPerSecond).round();
  final primary = candidates.first;

  final primaryArtist = primary.artist;
  if (primaryArtist != null) {
    if (cancel.cancelled || !budget.take()) return const FetchFailed();
    final url = lrclibGetUrl(
      primaryArtist,
      primary.title,
      lrclibAlbumParam(query.album),
      seconds,
    );
    final reply = await _get(client, url, userAgent);
    if (reply == null) return const FetchFailed();
    switch (parseLrclibGet(reply.status, reply.body)) {
      case FetchHit(:final value):
        if (value.durationMatches(query.duration)) {
          final found = value.found;
          if (found != null) return FetchHit(found);
        }
      case FetchFailed():
        return const FetchFailed();
      case FetchMiss():
        break;
    }
  }

  if (cancel.cancelled || !budget.take()) return const FetchFailed();
  final reply = await _get(
    client,
    lrclibSearchUrl(lrclibSearchParams(candidates)),
    userAgent,
  );
  if (reply == null) return const FetchFailed();
  switch (parseLrclibSearch(reply.status, reply.body)) {
    case FetchHit(:final value):
      final wanted = [for (final c in candidates) ...c.variants()];
      final found = chooseLrclibRecord(value, wanted, query.duration)?.found;
      return found == null ? const FetchMiss() : FetchHit(found);
    case FetchMiss():
      return const FetchMiss();
    case FetchFailed():
      return const FetchFailed();
  }
}

/// The user's own search: up to [maxLyricsCandidates] songs that have lyrics.
/// "artist - title" is searched by name first and, if that finds nothing, as
/// free text; anything else is free text.
Future<Fetch<List<LyricsCandidate>>> lrclibSearch({
  required http.Client client,
  required String userAgent,
  required String text,
  required LyricsCancel cancel,
}) async {
  final attempts = <List<(String, String)>>[];
  final split = splitQuery(text);
  if (split != null) {
    attempts.add([('track_name', split.title), ('artist_name', split.artist)]);
  }
  attempts.add([('q', text.trim())]);

  for (final params in attempts) {
    if (cancel.cancelled) return const FetchFailed();
    final reply = await _get(client, lrclibSearchUrl(params), userAgent);
    if (reply == null) return const FetchFailed();
    switch (parseLrclibSearch(reply.status, reply.body)) {
      case FetchHit(:final value):
        final list = lrclibCandidates(value);
        if (list.isNotEmpty) return FetchHit(list);
      case FetchMiss():
        break;
      case FetchFailed():
        return const FetchFailed();
    }
  }
  return const FetchMiss();
}
