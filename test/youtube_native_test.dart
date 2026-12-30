import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noir_player/core/services/discover_api.dart';
import 'package:noir_player/core/services/music_discovery_service.dart';
import 'package:noir_player/core/services/youtube_native.dart';

const _url =
    'https://rr5---sn-2uja-aixel.googlevideo.com/videoplayback?expire=1&c=ANDROID';

YouTubeAudio _audio({int length = 2500000}) => YouTubeAudio(
  videoId: 'SQdgdWayPhQ',
  url: _url,
  headers: const {'User-Agent': 'com.google.android.youtube/20'},
  contentLength: length,
);

/// A fake YouTube that serves [data] for ranged POSTs and records them.
MockClient _youtube(Uint8List data, List<http.Request> seen) => MockClient((
  request,
) async {
  seen.add(request);
  final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(request.headers['Range']!)!;
  final start = int.parse(m.group(1)!);
  final end = int.parse(m.group(2)!).clamp(0, data.length - 1);
  return http.Response.bytes(
    data.sublist(start, end + 1),
    206,
    headers: {'content-range': 'bytes $start-$end/${data.length}'},
  );
});

Uint8List _data(int n) => Uint8List.fromList(List.generate(n, (i) => i % 251));

Future<List<int>> _read(Stream<List<int>> s) async =>
    (await s.toList()).expand((c) => c).toList();

void main() {
  group('parseYouTubeAudio', () {
    test("reads the native side's answer", () {
      final audio = parseYouTubeAudio({
        'videoId': 'SQdgdWayPhQ',
        'title': 'Clairo - Softly',
        'durationMs': 185000,
        'url': _url,
        'headers': {'User-Agent': 'ua', 'Bad': 3},
        'contentLength': 2984113,
        'mime': 'audio/mp4',
        'ext': 'm4a',
      });
      expect(audio.videoId, 'SQdgdWayPhQ');
      expect(audio.title, 'Clairo - Softly');
      expect(audio.duration, const Duration(seconds: 185));
      expect(audio.headers, {'User-Agent': 'ua'});
      expect(audio.contentLength, 2984113);
      expect(audio.ext, 'm4a');
    });

    test('defaults for missing fields', () {
      final a = parseYouTubeAudio({'videoId': 'x', 'url': 'https://a/b'});
      expect(a.duration, isNull);
      expect(a.headers, isEmpty);
      expect(a.contentLength, -1);
      expect(a.mime, 'audio/mp4');
      expect(a.ext, 'm4a');
    });

    test('nothing playable is a clear error', () {
      for (final bad in <Map<String, Object?>?>[
        null,
        {},
        {'videoId': 'x'},
        {'videoId': 'x', 'url': 'http://insecure'},
        {'url': 'https://a/b'},
      ]) {
        expect(
          () => parseYouTubeAudio(bad),
          throwsA(isA<DiscoverException>()),
          reason: '$bad',
        );
      }
    });
  });

  group('friendlyYouTubeError', () {
    test('bot check', () {
      expect(
        friendlyYouTubeError(
          'SignInConfirmNotBotException: YouTube probably temporarily blocked '
          'anonymous watch access with this IP',
        ),
        contains("prove it isn't a bot"),
      );
      expect(
        friendlyYouTubeError(
          'ReCaptchaException: reCaptcha Challenge requested',
        ),
        contains("prove it isn't a bot"),
      );
    });

    test('unavailable videos and regions', () {
      expect(
        friendlyYouTubeError('ContentNotAvailableException: Got error'),
        contains("isn't available on YouTube"),
      );
      expect(
        friendlyYouTubeError('GeographicRestrictionException: not available'),
        contains('your country'),
      );
      expect(
        friendlyYouTubeError('AgeRestrictedContentException: age'),
        contains('age-restricted'),
      );
    });

    test('connection problems', () {
      for (final raw in [
        'UnknownHostException: Unable to resolve host "www.youtube.com"',
        'SocketTimeoutException: timeout',
        'ConnectException: Failed to connect',
      ]) {
        expect(friendlyYouTubeError(raw), contains("Couldn't reach YouTube"));
      }
    });

    test('HTTP refusals', () {
      expect(
        friendlyYouTubeError('IOException: HTTP 403 from YouTube'),
        contains('refused'),
      );
      expect(
        friendlyYouTubeError('IOException: HTTP 429 from YouTube'),
        contains('limiting'),
      );
    });

    test('anything else keeps its first line, shortened', () {
      expect(
        friendlyYouTubeError(null),
        "Couldn't get this song from YouTube.",
      );
      expect(
        friendlyYouTubeError('ParsingException: odd\nmore'),
        "Couldn't get this song from YouTube. (ParsingException: odd)",
      );
      expect(friendlyYouTubeError('x' * 300), endsWith('…)'));
    });
  });

  test('youTubeStreamRequest is shaped like NewPipe sends it', () {
    final r = youTubeStreamRequest(_audio(), 10, 20, 3);
    expect(r.method, 'POST');
    expect(r.url.toString(), '$_url&rn=3');
    expect(r.headers['Range'], 'bytes=10-20');
    expect(r.headers['User-Agent'], 'com.google.android.youtube/20');
    expect(r.bodyBytes, [0x78, 0]);
    // A link that already has a request number keeps it.
    final again = youTubeStreamRequest(
      YouTubeAudio(videoId: 'x', url: '$_url&rn=9'),
      0,
      1,
      4,
    );
    expect(again.url.toString(), '$_url&rn=9');
  });

  group('downloadErrorWithVpnHint', () {
    const hint =
        'A VPN may help: turn one on, or switch its country, and try again.';

    test('suggests a VPN for bot checks, country blocks, rate limits and '
        'network trouble', () {
      final bot = friendlyYouTubeError(
        'SignInConfirmNotBotException: YouTube probably temporarily blocked',
      );
      expect(downloadErrorWithVpnHint(bot), '$bot. $hint');
      final country = friendlyYouTubeError(
        'GeographicRestrictionException: not available',
      );
      expect(downloadErrorWithVpnHint(country), '$country. $hint');
      final limited = friendlyYouTubeError(
        'IOException: HTTP 429 from YouTube',
      );
      expect(downloadErrorWithVpnHint(limited), '$limited. $hint');
      final offline = friendlyYouTubeError('UnknownHostException: youtube');
      expect(downloadErrorWithVpnHint(offline), '$offline. $hint');
    });

    test('suggests a VPN for unknown errors', () {
      final unknown = friendlyYouTubeError('ParsingException: odd');
      expect(
        downloadErrorWithVpnHint(unknown),
        "Couldn't get this song from YouTube. (ParsingException: odd). $hint",
      );
    });

    test('adds no hint when a VPN cannot help', () {
      const noMatch = 'No matching YouTube video was found.';
      const ageLimited =
          "This song's video is age-restricted on YouTube, so it can't be "
          'played without signing in. Try another song.';
      const cancelled = 'Download cancelled.';
      const noSpace = 'Couldn\'t save this song. (ENOSPC: no space left)';
      const noSpaceRaw = 'Couldn\'t save this song (No space left on device)';
      const denied = 'Couldn\'t save this song (Permission denied)';
      const eacces = 'Couldn\'t save this song (EACCES)';
      const readOnly = 'Couldn\'t save this song (Read-only file system)';
      for (final message in [
        noMatch,
        ageLimited,
        cancelled,
        noSpace,
        noSpaceRaw,
        denied,
        eacces,
        readOnly,
      ]) {
        expect(downloadErrorWithVpnHint(message), message);
      }
      expect(
        downloadErrorWithVpnHint(
          friendlyYouTubeError('AgeRestrictedContentException'),
        ),
        isNot(contains('VPN')),
      );
    });

    test('keeps punctuation readable', () {
      expect(
        downloadErrorWithVpnHint('Couldn\'t reach YouTube.'),
        "Couldn't reach YouTube. $hint",
      );
      expect(
        downloadErrorWithVpnHint('Couldn\'t reach YouTube'),
        "Couldn't reach YouTube. $hint",
      );
      expect(
        downloadErrorWithVpnHint('Something odd (code 7)'),
        'Something odd (code 7). $hint',
      );
      expect(
        downloadErrorWithVpnHint('Something odd!  '),
        'Something odd! $hint',
      );
    });
  });

  group('YouTubeStreamSource', () {
    test('serves a range in 1 MiB requests', () async {
      final data = _data(2500000);
      final seen = <http.Request>[];
      final source = YouTubeStreamSource(_audio(), _youtube(data, seen));
      final r = await source.request(100, 2400000);
      expect(r.sourceLength, 2500000);
      expect(r.offset, 100);
      expect(r.contentLength, 2399900);
      expect(r.contentType, 'audio/mp4');
      final bytes = await _read(r.stream);
      expect(bytes.length, 2399900);
      expect(bytes, data.sublist(100, 2400000));
      expect(seen.map((s) => s.headers['Range']), [
        'bytes=100-1048675',
        'bytes=1048676-2097251',
        'bytes=2097252-2399999',
      ]);
      expect(seen.map((s) => s.url.queryParameters['rn']), ['0', '1', '2']);
    });

    test('the whole file when no range is asked', () async {
      final data = _data(5000);
      final source = YouTubeStreamSource(
        _audio(length: 5000),
        _youtube(data, []),
      );
      final r = await source.request();
      expect(r.contentLength, 5000);
      expect(await _read(r.stream), data);
    });

    test('learns the size from YouTube when it was not given', () async {
      final data = _data(3000);
      final seen = <http.Request>[];
      final source = YouTubeStreamSource(
        _audio(length: -1),
        _youtube(data, seen),
      );
      final r = await source.request(0, null);
      expect(r.sourceLength, 3000);
      expect(await _read(r.stream), data);
      expect(seen.first.headers['Range'], 'bytes=0-0');
    });

    test(
      'a whole-file answer to a ranged request is cut to the range',
      () async {
        final data = _data(4000);
        final client = MockClient((_) async => http.Response.bytes(data, 200));
        final source = YouTubeStreamSource(_audio(length: 4000), client);
        final r = await source.request(1000, 1500);
        expect(await _read(r.stream), data.sublist(1000, 1500));
      },
    );

    test('an error answer fails the stream', () async {
      final client = MockClient((_) async => http.Response('no', 403));
      final source = YouTubeStreamSource(_audio(length: 4000), client);
      final r = await source.request(0, 100);
      expect(_read(r.stream), throwsA(anything));
    });
  });

  test('a server error is retried, a refusal is not', () async {
    final data = _data(3000);
    var calls = 0;
    final flaky = MockClient((request) async {
      if (calls++ == 0) return http.Response('busy', 503);
      final m = RegExp(
        r'bytes=(\d+)-(\d+)',
      ).firstMatch(request.headers['Range']!)!;
      final start = int.parse(m.group(1)!);
      final end = int.parse(m.group(2)!).clamp(0, data.length - 1);
      return http.Response.bytes(data.sublist(start, end + 1), 206);
    });
    final r = await YouTubeStreamSource(_audio(length: 3000), flaky).request();
    expect(await _read(r.stream), data);
    expect(calls, 2);

    var refused = 0;
    final no = MockClient((_) async {
      refused++;
      return http.Response('no', 403);
    });
    final r2 = await YouTubeStreamSource(_audio(length: 3000), no).request();
    await expectLater(_read(r2.stream), throwsA(anything));
    expect(refused, 1);
  });

  group('YouTubeStreamSource healing itself', () {
    const short = Duration(milliseconds: 50);
    const fresh =
        'https://rr9---sn-fresh.googlevideo.com/videoplayback?expire=2';

    YouTubeAudio link(int length, {String mime = 'audio/mp4'}) => YouTubeAudio(
      videoId: 'SQdgdWayPhQ',
      url: fresh,
      contentLength: length,
      mime: mime,
    );

    (int, int) range(http.BaseRequest request) {
      final m = RegExp(
        r'bytes=(\d+)-(\d+)',
      ).firstMatch(request.headers['Range']!)!;
      return (int.parse(m.group(1)!), int.parse(m.group(2)!));
    }

    http.StreamedResponse part(Uint8List data, int start, int end) =>
        http.StreamedResponse(
          Stream.value(data.sublist(start, end + 1)),
          206,
        );

    test('a stalled body times out and resumes where it stopped', () async {
      final data = _data(3000);
      final asked = <int>[];
      final stalled = StreamController<List<int>>();
      final client = MockClient.streaming((request, _) async {
        final (start, end) = range(request);
        asked.add(start);
        if (asked.length > 1) return part(data, start, end);
        stalled.add(data.sublist(0, 500));
        return http.StreamedResponse(stalled.stream, 206);
      });
      final source = YouTubeStreamSource(
        _audio(length: 3000),
        client,
        idleTimeout: short,
        retryDelay: Duration.zero,
      );
      final r = await source.request();
      expect(await _read(r.stream), data);
      expect(asked, [0, 500]);
    });

    test('an answer that never comes times out', () async {
      final data = _data(3000);
      var calls = 0;
      final client = MockClient.streaming((request, _) {
        final (start, end) = range(request);
        return calls++ == 0
            ? Completer<http.StreamedResponse>().future
            : Future.value(part(data, start, end));
      });
      final source = YouTubeStreamSource(
        _audio(length: 3000),
        client,
        connectTimeout: short,
        retryDelay: Duration.zero,
      );
      expect(await _read((await source.request()).stream), data);
      expect(calls, 2);
    });

    test('a 403 gets a new link and carries on at the same byte', () async {
      final data = _data(2500000);
      final seen = <String>[];
      var refreshes = 0;
      final client = MockClient.streaming((request, _) async {
        final (start, end) = range(request);
        final isNew = request.url.host.contains('fresh');
        seen.add('${isNew ? 'new' : 'old'} $start');
        // The first link dies after one chunk.
        if (!isNew && start > 0) {
          return http.StreamedResponse(const Stream.empty(), 403);
        }
        return part(data, start, end);
      });
      final source = YouTubeStreamSource(
        _audio(),
        client,
        refresh: () async {
          refreshes++;
          return link(2500000);
        },
      );
      expect(await _read((await source.request()).stream), data);
      expect(refreshes, 1);
      expect(seen, [
        'old 0',
        'old 1048576',
        'new 1048576',
        'new 2097152',
      ]);
    });

    test('a new link to another file fails the stream', () async {
      for (final other in [link(2999), link(3000, mime: 'audio/webm')]) {
        var calls = 0;
        final client = MockClient.streaming((_, _) async {
          calls++;
          return http.StreamedResponse(const Stream.empty(), 403);
        });
        final source = YouTubeStreamSource(
          _audio(length: 3000),
          client,
          refresh: () async => other,
          retryDelay: Duration.zero,
        );
        final r = await source.request();
        await expectLater(_read(r.stream), throwsA(anything));
        expect(calls, 1);
      }
    });

    test('a request gets only so many new links', () async {
      var calls = 0;
      var refreshes = 0;
      final client = MockClient.streaming((_, _) async {
        calls++;
        return http.StreamedResponse(const Stream.empty(), 410);
      });
      final source = YouTubeStreamSource(
        _audio(length: 3000),
        client,
        refresh: () async {
          refreshes++;
          return link(3000);
        },
        retryDelay: Duration.zero,
      );
      final r = await source.request();
      await expectLater(_read(r.stream), throwsA(anything));
      expect(refreshes, 2);
      expect(calls, 3);
    });

    test('a connection that never works ends', () async {
      var calls = 0;
      final client = MockClient.streaming((_, _) async {
        calls++;
        throw http.ClientException('offline');
      });
      final source = YouTubeStreamSource(
        _audio(length: 3000),
        client,
        retryDelay: Duration.zero,
      );
      final r = await source.request();
      await expectLater(_read(r.stream), throwsA(anything));
      expect(calls, 3);
    });
  });

  group('decodeDownloaded', () {
    test('reads the stored map', () {
      expect(
        decodeDownloaded(
          '{"Song-Artist":"/Music/Song.m4a","Bad":3,"Empty":""}',
        ),
        {'Song-Artist': '/Music/Song.m4a'},
      );
    });

    test('nothing or junk is empty', () {
      for (final bad in [null, '', 'not json', '[]', '"x"']) {
        expect(decodeDownloaded(bad), isEmpty, reason: '$bad');
      }
    });
  });
}
