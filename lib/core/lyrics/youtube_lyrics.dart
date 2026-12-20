// Timed lyrics from YouTube Music, the ones its player shows with the song
// (usually licensed from Musixmatch). Finding them takes three requests: a
// search for the song's video, the video's "watch next" page, which names its
// lyrics page, and that page. A song whose video is already known skips the
// search.
//
// A port of the desktop app's `src/lyrics/youtube.rs`.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../services/youtube_search.dart';
import 'clean.dart';
import 'lyrics_http.dart';
import 'lyrics_model.dart';

const String ytNextEndpoint =
    'https://music.youtube.com/youtubei/v1/next?prettyPrint=false';
const String ytBrowseEndpoint =
    'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false';
const String ytWebClientVersion = '1.20241111.01.00';
const String ytWebUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const String ytAndroidClientVersion = '7.21.50';
const String ytAndroidUserAgent =
    'com.google.android.apps.youtube.music/7.21.50 (Linux; U; Android 14) gzip';

/// How far a search result's length may differ from the song's.
const Duration ytDurationTolerance = Duration(seconds: 3);

/// More lines than any real song has; keeps a hostile answer small.
const int ytMaxLines = 2000;

final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// Whether [id] looks like a YouTube video id.
bool isYouTubeVideoId(String id) => _videoIdPattern.hasMatch(id);

/// The first search result that is this song: within three seconds of its
/// length and matching on title (and artist, unless the title is exact).
YouTubeSongHit? pickYouTubeSong(
  List<YouTubeSongHit> songs,
  List<Cleaned> wanted,
  Duration duration,
) {
  for (final song in songs) {
    final length = song.duration;
    if (length == null || (length - duration).abs() > ytDurationTolerance) {
      continue;
    }
    if (matchScore(song.title, song.artist, wanted) != null) return song;
  }
  return null;
}

Object? _at(Object? node, List<Object> path) {
  var current = node;
  for (final key in path) {
    if (key is int) {
      if (current is! List || key < 0 || key >= current.length) return null;
      current = current[key];
    } else {
      if (current is! Map) return null;
      current = current[key];
    }
  }
  return current;
}

/// The browse id of the lyrics page, which is the one starting `MPLYt`, among
/// the tabs of a watch-next answer. Videos without lyrics have no such tab.
String? ytLyricsBrowseId(Object? root) {
  final tabs = _at(root, const [
    'contents',
    'singleColumnMusicWatchNextResultsRenderer',
    'tabbedRenderer',
    'watchNextTabbedResultsRenderer',
    'tabs',
  ]);
  if (tabs is! List) return null;
  for (final tab in tabs) {
    final id = _at(tab, const [
      'tabRenderer',
      'endpoint',
      'browseEndpoint',
      'browseId',
    ]);
    if (id is String && id.startsWith('MPLYt')) return id;
  }
  return null;
}

/// The synced lines of a lyrics page, and who they came from, as in "Source:
/// Musixmatch". Null when the page has no timed lyrics.
({List<LyricLine> lines, String? credit})? ytTimedLyrics(Object? root) {
  final data = _at(root, const [
    'contents',
    'elementRenderer',
    'newElement',
    'type',
    'componentType',
    'model',
    'timedLyricsModel',
    'lyricsData',
  ]);
  if (data is! Map) return null;
  final raw = data['timedLyricsData'];
  if (raw is! List) return null;

  final timed = <({int start, String text})>[];
  for (final line in raw.take(ytMaxLines)) {
    final text = line is Map ? line['lyricLine'] : null;
    if (text is! String) continue;
    final start = _at(line, const ['cueRange', 'startTimeMilliseconds']);
    int? millis;
    if (start is String) {
      millis = int.tryParse(start.trim());
    } else if (start is int) {
      millis = start;
    }
    if (millis == null || millis < 0) continue;
    timed.add((start: millis, text: text.trim()));
  }
  if (timed.every((line) => line.text.isEmpty)) return null;

  // A stable sort by start time.
  final order = List<int>.generate(timed.length, (i) => i)
    ..sort((a, b) {
      final byTime = timed[a].start.compareTo(timed[b].start);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  final lines = [
    for (final i in order)
      LyricLine(
        time: Duration(milliseconds: timed[i].start),
        text: timed[i].text,
      ),
  ];

  final message = data['sourceMessage'];
  String? credit;
  if (message is String) {
    var text = message.trim();
    if (text.startsWith('Source:')) text = text.substring('Source:'.length);
    text = text.trim();
    if (text.isNotEmpty) credit = text;
  }
  return (lines: lines, credit: credit);
}

String ytWebBody(String videoId) => jsonEncode({
  'context': {
    'client': {
      'clientName': 'WEB_REMIX',
      'clientVersion': ytWebClientVersion,
      'hl': 'en',
      'gl': 'US',
    },
  },
  'videoId': videoId,
  'isAudioOnly': true,
});

String ytBrowseBody(String browseId) => jsonEncode({
  'context': {
    'client': {
      'clientName': 'ANDROID_MUSIC',
      'clientVersion': ytAndroidClientVersion,
    },
  },
  'browseId': browseId,
});

/// A JSON answer from YouTube Music, or null when the request failed or the
/// answer was not 200 JSON. (`jsonDecode` may legitimately give null, so the
/// result is wrapped.)
Future<({Object? json})?> _post(
  http.Client client,
  String userAgent,
  String url,
  String body,
) async {
  final request = http.Request('POST', Uri.parse(url))
    ..headers.addAll({
      'user-agent': userAgent,
      'content-type': 'application/json',
      'origin': 'https://music.youtube.com',
      'referer': 'https://music.youtube.com/',
    })
    ..bodyBytes = utf8.encode(body);
  final reply = await sendLyricsRequest(client, request);
  if (reply == null || reply.status != 200) return null;
  try {
    return (json: jsonDecode(reply.body));
  } on FormatException {
    return null;
  }
}

/// The timed lyrics of a video: two requests.
Future<Fetch<Lyrics>> ytFetchLyrics({
  required http.Client client,
  required String videoId,
  required RequestBudget budget,
  required LyricsCancel cancel,
}) async {
  if (!isYouTubeVideoId(videoId)) return const FetchMiss();
  if (cancel.cancelled || !budget.take()) return const FetchFailed();
  final next = await _post(
    client,
    ytWebUserAgent,
    ytNextEndpoint,
    ytWebBody(videoId),
  );
  if (next == null) return const FetchFailed();
  final browseId = ytLyricsBrowseId(next.json);
  if (browseId == null) return const FetchMiss();
  if (cancel.cancelled || !budget.take()) return const FetchFailed();
  final page = await _post(
    client,
    ytAndroidUserAgent,
    ytBrowseEndpoint,
    ytBrowseBody(browseId),
  );
  if (page == null) return const FetchFailed();
  final timed = ytTimedLyrics(page.json);
  if (timed == null) return const FetchMiss();
  return FetchHit(
    Lyrics(
      lines: timed.lines,
      synced: true,
      source: LyricsSource.youtubeMusic,
      credit: timed.credit,
    ),
  );
}

/// Finds the song on YouTube Music, then its timed lyrics. The video is the
/// one the song is already known by ([LyricsQuery.videoId]); otherwise the
/// song is searched for by artist and title and the result of the right length
/// is used.
Future<Fetch<Lyrics>> ytLookup({
  required http.Client client,
  required YouTubeSearch search,
  required LyricsQuery query,
  required List<Cleaned> candidates,
  required RequestBudget budget,
  required LyricsCancel cancel,
}) async {
  final known = query.videoId;
  if (known != null && isYouTubeVideoId(known)) {
    return ytFetchLyrics(
      client: client,
      videoId: known,
      budget: budget,
      cancel: cancel,
    );
  }
  final primary = candidates.first;
  final words = '${primary.artist ?? ''} ${primary.title}'.trim();
  if (words.isEmpty || cancel.cancelled || !budget.take()) {
    return const FetchFailed();
  }
  final List<YouTubeSongHit> songs;
  try {
    songs = await search.songHits(words, timeout: lyricsRequestTimeout);
  } catch (_) {
    return const FetchFailed();
  }
  final wanted = [for (final c in candidates) ...c.variants()];
  final song = pickYouTubeSong(songs, wanted, query.duration);
  if (song == null) return const FetchMiss();
  return ytFetchLyrics(
    client: client,
    videoId: song.videoId,
    budget: budget,
    cancel: cancel,
  );
}
