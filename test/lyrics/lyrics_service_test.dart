// The lyrics lookup end to end against a mock HTTP client: the order of the
// sources, the request budget, what is cached and what never is, the user's
// own choices and the timing offset. No network, no platform plugins.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noir_player/core/lyrics/lyrics_cache.dart';
import 'package:noir_player/core/lyrics/lyrics_model.dart';
import 'package:noir_player/core/lyrics/lyrics_service.dart';

const lrclibRecord =
    '{"trackName":"End Of Beginning","artistName":"Djo","albumName":"DECIDE","duration":159.0,"instrumental":false,"plainLyrics":"I\'ll be in the end\\nOf beginning","syncedLyrics":"[00:12.50] I\'ll be in the end\\n[00:15.00] Of beginning"}';
const lrclibPlainOnly =
    '{"trackName":"End Of Beginning","artistName":"Djo","duration":159,"plainLyrics":"just words","syncedLyrics":null}';
const lrclibInstrumental =
    '{"trackName":"End Of Beginning","artistName":"Djo","duration":159,"instrumental":true}';
const trackNotFound = '{"code":404,"name":"TrackNotFound"}';

const nextPage =
    '{"contents":{"singleColumnMusicWatchNextResultsRenderer":{"tabbedRenderer":{"watchNextTabbedResultsRenderer":{"tabs":[{"tabRenderer":{"endpoint":{"browseEndpoint":{"browseId":"MPLYt_abc"}}}}]}}}}}';
const lyricsPage =
    '{"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":{"timedLyricsModel":{"lyricsData":{"timedLyricsData":[{"lyricLine":"I\'ll be in the end","cueRange":{"startTimeMilliseconds":"12500"}},{"lyricLine":"Of beginning","cueRange":{"startTimeMilliseconds":"15000"}}],"sourceMessage":"Source: Musixmatch"}}}}}}}}}';

String searchAnswer(String id, String title, String artist, String clock) =>
    jsonEncode({
      'contents': [
        {
          'musicResponsiveListItemRenderer': {
            'playlistItemData': {'videoId': id},
            'flexColumns': [
              {
                'musicResponsiveListItemFlexColumnRenderer': {
                  'text': {
                    'runs': [
                      {'text': title},
                    ],
                  },
                },
              },
              {
                'musicResponsiveListItemFlexColumnRenderer': {
                  'text': {
                    'runs': [
                      {
                        'text': artist,
                        'navigationEndpoint': {
                          'browseEndpoint': {
                            'browseEndpointContextSupportedConfigs': {
                              'browseEndpointContextMusicConfig': {
                                'pageType': 'MUSIC_PAGE_TYPE_ARTIST',
                              },
                            },
                          },
                        },
                      },
                      {'text': ' • '},
                      {'text': clock},
                    ],
                  },
                },
              },
            ],
          },
        },
      ],
    });

http.Response jsonReply(String body, [int status = 200]) => http.Response(
  body,
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// A scripted LRCLIB and YouTube Music, recording every request.
class Fake {
  final List<http.Request> requests = [];

  String Function(Uri url) lrclibGet = (_) => '404:$trackNotFound';
  String Function(Uri url) lrclibSearch = (_) => '200:[]';
  String youtubeSearch = '200:{}';
  String next = '200:{}';
  String browse = '200:{}';

  /// Set to make every request fail like a dead connection.
  bool offline = false;

  Iterable<http.Request> get lrclib =>
      requests.where((r) => r.url.host == 'lrclib.net');
  Iterable<http.Request> get youtube =>
      requests.where((r) => r.url.host == 'music.youtube.com');

  http.Response _reply(String scripted) {
    final colon = scripted.indexOf(':');
    return jsonReply(
      scripted.substring(colon + 1),
      int.parse(scripted.substring(0, colon)),
    );
  }

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    if (offline) throw const SocketException('offline');
    final path = request.url.path;
    switch (path) {
      case '/api/get':
        return _reply(lrclibGet(request.url));
      case '/api/search':
        return _reply(lrclibSearch(request.url));
      case '/youtubei/v1/search':
        return _reply(youtubeSearch);
      case '/youtubei/v1/next':
        return _reply(next);
      case '/youtubei/v1/browse':
        return _reply(browse);
    }
    return http.Response('unexpected $path', 500);
  }
}

LyricsQuery query({
  String title = 'End Of Beginning',
  String artist = 'Djo',
  String album = 'DECIDE',
  int seconds = 159,
  String? path,
  String? videoId,
}) => LyricsQuery(
  path: path,
  title: title,
  artist: artist,
  album: album,
  duration: Duration(seconds: seconds),
  videoId: videoId,
);

void main() {
  late Fake fake;
  late LyricsCache cache;
  late int now;

  LyricsService service({Future<String?> Function(String path)? embedded}) {
    return LyricsService(
      client: MockClient(fake.handle),
      loadCache: () async => cache,
      appVersion: () async => '9.9.9',
      embeddedReader: embedded ?? (_) async => null,
      clock: () => now,
    );
  }

  setUp(() {
    fake = Fake();
    cache = LyricsCache.inMemory();
    now = 1000000;
  });

  Lyrics found(LyricsOutcome outcome) => (outcome as LyricsFound).lyrics;

  group('online', () {
    test('LRCLIB /api/get with a polite User-Agent finds synced lyrics', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final outcome = await service().resolve(
        query(album: 'Unknown Album'),
        online: true,
      );
      final lyrics = found(outcome);
      expect(lyrics.synced, isTrue);
      expect(lyrics.source, LyricsSource.lrclib);
      expect(lyrics.attribution, 'LRCLIB');
      expect(lyrics.lines, hasLength(2));
      expect(fake.requests, hasLength(1));
      final request = fake.requests.single;
      expect(
        request.headers['user-agent'],
        'NoirPlayer/9.9.9 (https://github.com/Abdullah-Masood-05/noir-music-player-android)',
      );
      expect(request.url.queryParameters, {
        'artist_name': 'Djo',
        'track_name': 'End Of Beginning',
        'duration': '159',
      });
    });

    test('a real album is sent', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      await service().resolve(query(), online: true);
      expect(fake.requests.single.url.queryParameters['album_name'], 'DECIDE');
    });

    test('a get that is more than two seconds off is not accepted', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final outcome = await service().resolve(
        query(seconds: 165),
        online: true,
      );
      // Falls through to search, then YouTube, and finds nothing.
      expect(outcome, isA<LyricsNotFound>());
      expect(fake.lrclib.map((r) => r.url.path), ['/api/get', '/api/search']);
    });

    test('after a 404 the search picks the best record', () async {
      fake.lrclibSearch = (_) => '200:[$lrclibPlainOnly,$lrclibRecord]';
      final outcome = await service().resolve(query(), online: true);
      expect(found(outcome).synced, isTrue);
      expect(fake.lrclib.map((r) => r.url.path), ['/api/get', '/api/search']);
      expect(fake.lrclib.last.url.queryParameters, {
        'track_name': 'End Of Beginning',
        'artist_name': 'Djo',
      });
    });

    test('an instrumental is reported and cached', () async {
      fake.lrclibGet = (_) => '200:$lrclibInstrumental';
      final lookup = service();
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsInstrumental>(),
      );
      fake.requests.clear();
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsInstrumental>(),
      );
      expect(fake.requests, isEmpty);
    });

    test('hits are cached and served without a request', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final lookup = service();
      await lookup.resolve(query(), online: true);
      fake.requests.clear();
      final again = await lookup.resolve(query(), online: true);
      expect(found(again).synced, isTrue);
      expect(fake.requests, isEmpty);
      // Same song under a noisier name, from another folder.
      final renamed = await lookup.resolve(
        query(title: 'Djo - End Of Beginning (Official Video)', artist: ''),
        online: true,
      );
      expect(found(renamed).synced, isTrue);
      expect(fake.requests, isEmpty);
    });

    test('YouTube Music timed lyrics when LRCLIB has none', () async {
      fake.youtubeSearch = '200:${searchAnswer('dDRPzSM8SYs', 'End Of Beginning', 'Djo', '2:39')}';
      fake.next = '200:$nextPage';
      fake.browse = '200:$lyricsPage';
      final outcome = await service().resolve(query(), online: true);
      final lyrics = found(outcome);
      expect(lyrics.source, LyricsSource.youtubeMusic);
      expect(lyrics.credit, 'Musixmatch');
      expect(lyrics.attribution, 'YouTube Music · Musixmatch');
      expect(lyrics.lines, hasLength(2));
      expect(cache.get(query().key, now), isNotNull);

      expect(fake.youtube.map((r) => r.url.path), [
        '/youtubei/v1/search',
        '/youtubei/v1/next',
        '/youtubei/v1/browse',
      ]);
      final nextRequest = fake.youtube.elementAt(1);
      expect(nextRequest.url.queryParameters['prettyPrint'], 'false');
      expect(nextRequest.headers['origin'], 'https://music.youtube.com');
      expect(nextRequest.headers['referer'], 'https://music.youtube.com/');
      expect(nextRequest.headers['content-type'], startsWith('application/json'));
      final nextBody = jsonDecode(nextRequest.body) as Map;
      expect(nextBody['videoId'], 'dDRPzSM8SYs');
      expect(nextBody['context']['client']['clientName'], 'WEB_REMIX');
      final browseRequest = fake.youtube.last;
      expect(
        browseRequest.headers['user-agent'],
        startsWith('com.google.android.apps.youtube.music/'),
      );
      final browseBody = jsonDecode(browseRequest.body) as Map;
      expect(browseBody['browseId'], 'MPLYt_abc');
      expect(browseBody['context']['client']['clientName'], 'ANDROID_MUSIC');
    });

    test('a known video skips the search', () async {
      fake.next = '200:$nextPage';
      fake.browse = '200:$lyricsPage';
      final outcome = await service().resolve(
        query(videoId: 'dDRPzSM8SYs'),
        online: true,
      );
      expect(found(outcome).source, LyricsSource.youtubeMusic);
      expect(fake.youtube.map((r) => r.url.path), [
        '/youtubei/v1/next',
        '/youtubei/v1/browse',
      ]);
    });

    test('a search result of the wrong length is not used', () async {
      fake.youtubeSearch = '200:${searchAnswer('dDRPzSM8SYs', 'End Of Beginning', 'Djo', '3:45')}';
      final outcome = await service().resolve(query(), online: true);
      expect(outcome, isA<LyricsNotFound>());
      expect(fake.youtube.map((r) => r.url.path), ['/youtubei/v1/search']);
    });

    test('LRCLIB plain lyrics are the last resort', () async {
      fake.lrclibGet = (_) => '200:$lrclibPlainOnly';
      final outcome = await service().resolve(query(), online: true);
      final lyrics = found(outcome);
      expect(lyrics.synced, isFalse);
      expect(lyrics.lines.single.text, 'just words');
      // Every source answered, so it is remembered.
      expect(cache.get(query().key, now), isNotNull);
    });

    test('a 429 stops LRCLIB but YouTube Music is still tried', () async {
      fake.lrclibGet = (_) => '429:{}';
      fake.youtubeSearch = '200:${searchAnswer('dDRPzSM8SYs', 'End Of Beginning', 'Djo', '2:39')}';
      fake.next = '200:$nextPage';
      fake.browse = '200:$lyricsPage';
      final outcome = await service().resolve(query(), online: true);
      expect(found(outcome).source, LyricsSource.youtubeMusic);
      expect(fake.lrclib.map((r) => r.url.path), ['/api/get']);
      expect(fake.youtube, hasLength(3));
    });

    test('a request costs at most five', () async {
      fake.youtubeSearch = '200:${searchAnswer('dDRPzSM8SYs', 'End Of Beginning', 'Djo', '2:39')}';
      fake.next = '200:$nextPage';
      fake.browse = '500:{}';
      final outcome = await service().resolve(query(), online: true);
      // get, search, YouTube search, next, browse.
      expect(fake.requests, hasLength(5));
      expect(outcome, isA<LyricsUnavailable>());
    });

    test('a song with no artist tries both readings of the title', () async {
      fake.lrclibSearch = (url) => url.queryParameters.containsKey('q')
          ? '200:[$lrclibRecord]'
          : '200:[]';
      final outcome = await service().resolve(
        query(title: 'End Of Beginning - Djo', artist: 'Unknown Artist'),
        online: true,
      );
      expect(found(outcome).synced, isTrue);
      // The first reading is asked exactly, then both go into a free-text
      // search, which finds the right record.
      expect(fake.lrclib.map((r) => r.url.path), ['/api/get', '/api/search']);
      expect(fake.lrclib.last.url.queryParameters['q'], 'End Of Beginning Djo');
    });
  });

  group('what is cached', () {
    test('"not found" is cached, then asked again after 24 hours', () async {
      final lookup = service();
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsNotFound>(),
      );
      final first = fake.requests.length;
      expect(first, greaterThan(0));
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsNotFound>(),
      );
      expect(fake.requests, hasLength(first));

      now += notFoundTtlSeconds + 1;
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final later = await lookup.resolve(query(), online: true);
      expect(found(later).synced, isTrue);
    });

    test('network errors, timeouts and 429/503 are never cached', () async {
      final lookup = service();
      fake.offline = true;
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsUnavailable>(),
      );
      expect(cache.length, 0);

      fake.offline = false;
      fake.lrclibGet = (_) => '503:{}';
      fake.youtubeSearch = '429:{}';
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsUnavailable>(),
      );
      expect(cache.length, 0);

      // The service recovers: the same song is asked again and found.
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      expect(found(await lookup.resolve(query(), online: true)).synced, isTrue);
      expect(cache.length, 1);
    });

    test('plain lyrics found while YouTube Music was down are not cached', () async {
      fake.lrclibGet = (_) => '200:$lrclibPlainOnly';
      fake.youtubeSearch = '500:{}';
      final outcome = await service().resolve(query(), online: true);
      expect(found(outcome).synced, isFalse);
      expect(cache.length, 0);
    });

    test('a malformed answer is a failure, not a miss', () async {
      fake.lrclibGet = (_) => '200:not json';
      fake.youtubeSearch = '200:also not json';
      final outcome = await service().resolve(query(), online: true);
      expect(outcome, isA<LyricsUnavailable>());
      expect(cache.length, 0);
    });

    test('a lookup cancelled by a song change stores nothing', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final cancel = LyricsCancel()..cancelled = true;
      final outcome = await service().resolve(
        query(),
        online: true,
        cancel: cancel,
      );
      expect(outcome, isA<LyricsUnavailable>());
      expect(cache.length, 0);
    });

    test('with Online lyrics off nothing is asked or remembered', () async {
      final lookup = service();
      expect(
        await lookup.resolve(query(), online: false),
        isA<LyricsNotFound>(),
      );
      expect(fake.requests, isEmpty);
      expect(cache.length, 0);
    });

    test('with Online lyrics off a cached hit is still served', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final lookup = service();
      await lookup.resolve(query(), online: true);
      fake.requests.clear();
      final outcome = await lookup.resolve(query(), online: false);
      expect(found(outcome).synced, isTrue);
      expect(fake.requests, isEmpty);
    });
  });

  group('the user\'s own choice', () {
    LyricsCandidate pick() => LyricsCandidate(
      artist: 'Djo',
      title: 'End Of Beginning',
      duration: const Duration(seconds: 159),
      synced: false,
      outcome: const LyricsFound(
        Lyrics(
          lines: [LyricLine(text: 'my pick')],
          synced: false,
          source: LyricsSource.lrclib,
        ),
      ),
    );

    test('a picked result wins, even offline, and never expires', () async {
      final lookup = service();
      await lookup.chooseCandidate(query(), pick());
      fake.requests.clear();
      now += 100 * notFoundTtlSeconds;
      final outcome = await lookup.resolve(query(), online: false);
      expect(found(outcome).lines.single.text, 'my pick');
      expect(fake.requests, isEmpty);
    });

    test('a pick wins over a sidecar file', () async {
      final dir = await Directory.systemTemp.createTemp('noir-lyrics-pick');
      addTearDown(() => dir.delete(recursive: true));
      final song = '${dir.path}/Song.mp3';
      File('${dir.path}/Song.lrc').writeAsStringSync('[00:01.00]from file');
      final lookup = service();
      await lookup.chooseCandidate(query(path: song), pick());
      final outcome = await lookup.resolve(query(path: song), online: true);
      expect(found(outcome).lines.single.text, 'my pick');
    });

    test('"No lyrics for this song" sticks until the choice is undone', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final lookup = service();
      await lookup.markNoLyrics(query());
      expect(
        await lookup.resolve(query(), online: true),
        isA<LyricsNotFound>(),
      );
      expect(fake.requests, isEmpty);

      // "Use automatic".
      await lookup.forget(query());
      expect(found(await lookup.resolve(query(), online: true)).synced, isTrue);
    });
  });

  group('timing offset', () {
    test('is kept per song, capped at thirty seconds and zero is forgotten', () async {
      final lookup = service();
      expect(await lookup.offsetFor(query()), 0);
      await lookup.saveOffset(query(), 1500);
      expect(await lookup.offsetFor(query()), 1500);
      await lookup.saveOffset(query(), 99999);
      expect(await lookup.offsetFor(query()), 30000);
      await lookup.saveOffset(query(), -99999);
      expect(await lookup.offsetFor(query()), -30000);
      await lookup.saveOffset(query(), 0);
      expect(await lookup.offsetFor(query()), 0);
      expect(await lookup.offsetFor(query(title: 'Another')), 0);
    });

    test('and a pick survive a restart', () async {
      final dir = await Directory.systemTemp.createTemp('noir-lyrics-persist');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/lyrics-cache.json');

      final first = LyricsService(
        client: MockClient(fake.handle),
        loadCache: () => LyricsCache.load(file),
        embeddedReader: (_) async => null,
        clock: () => now,
      );
      await first.saveOffset(query(), -500);
      await first.markNoLyrics(query());
      await first.flush();

      final second = LyricsService(
        client: MockClient(fake.handle),
        loadCache: () => LyricsCache.load(file),
        embeddedReader: (_) async => null,
        clock: () => now,
      );
      expect(await second.offsetFor(query()), -500);
      expect(
        await second.resolve(query(), online: true),
        isA<LyricsNotFound>(),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('files', () {
    late Directory dir;
    late String song;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('noir-lyrics-files');
      song = '${dir.path}/Song.mp3';
      File(song).writeAsBytesSync([0]);
    });

    tearDown(() => dir.delete(recursive: true));

    test('a .lrc next to the song wins over .txt and ignores the case', () async {
      final lookup = service();
      File('${dir.path}/Song.TXT').writeAsStringSync('plain words');
      var lyrics = found(await lookup.resolve(query(path: song), online: false));
      expect(lyrics.source, LyricsSource.localTxt);
      expect(lyrics.synced, isFalse);

      File('${dir.path}/Song.LrC').writeAsStringSync('[00:01.00]timed');
      lyrics = found(await lookup.resolve(query(path: song), online: false));
      expect(lyrics.source, LyricsSource.localLrc);
      expect(lyrics.synced, isTrue);
      expect(lyrics.lines[0].text, 'timed');
      expect(lyrics.attribution, 'Local .lrc');
      expect(fake.requests, isEmpty);
    });

    test("another song's file is not this song's", () async {
      File('${dir.path}/Other.lrc').writeAsStringSync('[00:01.00]other');
      final outcome = await service().resolve(
        query(path: song),
        online: false,
      );
      expect(outcome, isA<LyricsNotFound>());
    });

    test('an empty .lrc falls through to the .txt', () async {
      File('${dir.path}/Song.lrc').writeAsStringSync('\n');
      File('${dir.path}/Song.txt').writeAsStringSync('words');
      final outcome = await service().resolve(
        query(path: song),
        online: false,
      );
      expect(found(outcome).source, LyricsSource.localTxt);
    });

    test('a text file with stamps and a byte order mark is synced', () async {
      File('${dir.path}/Song.txt').writeAsStringSync(
        '﻿[00:01.00]a\r\n[00:02.00]b',
      );
      final lyrics = found(
        await service().resolve(query(path: song), online: false),
      );
      expect(lyrics.synced, isTrue);
      expect(lyrics.lines, hasLength(2));
    });

    test('a file over 1 MB is not a lyrics file', () async {
      File('${dir.path}/Song.lrc').writeAsBytesSync(
        List.filled(maxLyricsFileBytes + 1, 0x61),
      );
      final outcome = await service().resolve(
        query(path: song),
        online: false,
      );
      expect(outcome, isA<LyricsNotFound>());
    });

    test('a missing or unreadable folder is skipped silently', () async {
      final outcome = await service().resolve(
        query(path: '${dir.path}/nowhere/Song.mp3'),
        online: false,
      );
      expect(outcome, isA<LyricsNotFound>());
    });

    test('embedded synced lyrics are read and parsed', () async {
      final lookup = service(embedded: (_) async => '[00:01.00]a\n[00:02.00]b');
      final lyrics = found(await lookup.resolve(query(path: song), online: false));
      expect(lyrics.source, LyricsSource.embedded);
      expect(lyrics.synced, isTrue);
      expect(lyrics.attribution, 'Embedded');
    });

    test('embedded plain lyrics are shown unsynced', () async {
      final lookup = service(embedded: (_) async => 'one\ntwo');
      final lyrics = found(await lookup.resolve(query(path: song), online: false));
      expect(lyrics.synced, isFalse);
      expect(lyrics.lines, hasLength(2));
    });

    test('a sidecar comes before embedded lyrics, which come before the cache', () async {
      final lookup = service(embedded: (_) async => 'embedded words');
      cache.put(
        query().key,
        const StoredNotFound(),
        pinned: false,
        now: now,
      );

      var outcome = await lookup.resolve(query(path: song), online: true);
      expect(found(outcome).source, LyricsSource.embedded);

      File('${dir.path}/Song.txt').writeAsStringSync('sidecar words');
      outcome = await lookup.resolve(query(path: song), online: true);
      expect(found(outcome).source, LyricsSource.localTxt);
      expect(fake.requests, isEmpty);
    });

    test('a reader that fails falls through to the online lookup', () async {
      fake.lrclibGet = (_) => '200:$lrclibRecord';
      final lookup = service(embedded: (_) async => throw StateError('boom'));
      final outcome = await lookup.resolve(query(path: song), online: true);
      expect(found(outcome).source, LyricsSource.lrclib);
    });
  });

  group('search again', () {
    test('lists up to eight, collapsing duplicates, even with no setting', () async {
      fake.lrclibSearch = (url) {
        final items = [
          for (var i = 0; i < 12; i++)
            '{"trackName":"Song $i","artistName":"A","duration":${100 + i},"plainLyrics":"x","syncedLyrics":null}',
          '{"trackName":"Song 0","artistName":"a","duration":100,"plainLyrics":"x","syncedLyrics":null}',
        ];
        return '200:[${items.join(',')}]';
      };
      final list = await service().search('A - Song');
      expect(list, hasLength(8));
      expect(list.first.title, 'Song 0');
      expect(list.first.badge, 'Plain');
      expect(
        fake.lrclib.first.url.queryParameters,
        {'track_name': 'Song', 'artist_name': 'A'},
      );
    });

    test('falls back to free text when the names find nothing', () async {
      fake.lrclibSearch = (url) =>
          url.queryParameters.containsKey('q') ? '200:[$lrclibRecord]' : '200:[]';
      final list = await service().search('Djo - End Of Beginning');
      expect(list.single.badge, 'Synced');
      expect(fake.lrclib, hasLength(2));
      expect(fake.lrclib.last.url.queryParameters, {'q': 'Djo - End Of Beginning'});
    });

    test('no matches is an empty list and an empty box asks nothing', () async {
      expect(await service().search('nothing like this'), isEmpty);
      fake.requests.clear();
      expect(await service().search('   '), isEmpty);
      expect(fake.requests, isEmpty);
    });

    test('an unreachable LRCLIB is an error, not an empty list', () async {
      fake.lrclibSearch = (_) => '503:{}';
      expect(
        service().search('Djo - End Of Beginning'),
        throwsA(isA<LyricsSearchException>()),
      );
    });

    test('searching does not touch the cache', () async {
      fake.lrclibSearch = (_) => '200:[$lrclibRecord]';
      await service().search('Djo - End Of Beginning');
      expect(cache.length, 0);
    });
  });
}
