// Cancelling a Discover song while it loads or downloads.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noir_player/core/models/discovered_track.dart';
import 'package:noir_player/core/services/cover_lookup.dart';
import 'package:noir_player/core/services/discover_api.dart';
import 'package:noir_player/core/services/music_discovery_service.dart';
import 'package:noir_player/core/services/youtube_native.dart';
import 'package:noir_player/core/state/covers.dart';
import 'package:noir_player/core/state/library.dart';
import 'package:noir_player/core/state/settings.dart';
import 'package:noir_player/screens/discover/discover_screen.dart';
import 'package:on_audio_query/on_audio_query.dart' show OnAudioQuery, SongModel;
import 'package:shared_preferences/shared_preferences.dart';

const _link = 'https://cdn.example.com/song.mp3';
const _videoId = 'dDRPzSM8SYs';
const _key = 'Enemy-Imagine Dragons';

final _track = DiscoveredTrack(
  name: 'Enemy',
  artist: 'Imagine Dragons',
  imageUrl: '',
  youtubeVideoId: _videoId,
);

Uint8List _data(int n) => Uint8List.fromList(List.generate(n, (i) => i % 251));

http.StreamedResponse _json(Object body) => http.StreamedResponse(
  Stream.value(utf8.encode(jsonEncode(body))),
  200,
);

http.StreamedResponse _bytes(List<int> bytes, [int status = 200]) =>
    http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
    );

/// A request that never answers, and ends only when it is aborted.
Future<http.StreamedResponse> _hang(http.BaseRequest request) async {
  await (request as http.Abortable).abortTrigger;
  throw http.RequestAbortedException(request.url);
}

/// An answer that sends [first] and then stalls until aborted.
http.StreamedResponse _stall(http.BaseRequest request, List<int> first) {
  final body = StreamController<List<int>>()..add(first);
  unawaited(
    (request as http.Abortable).abortTrigger!.then((_) {
      body.addError(http.RequestAbortedException(request.url));
      return body.close();
    }),
  );
  return http.StreamedResponse(body.stream, 200, contentLength: 100000);
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  const media = MethodChannel('com.lucasjosino.on_audio_query');
  const youtube = MethodChannel('test/cancel_youtube');

  late Directory music;
  late Directory temp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    music = await Directory.systemTemp.createTemp('noir_music');
    temp = await Directory.systemTemp.createTemp('noir_temp');
    messenger.setMockMethodCallHandler(permissions, (call) async => 1);
    messenger.setMockMethodCallHandler(media, (call) async => true);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(permissions, null);
    messenger.setMockMethodCallHandler(media, null);
    messenger.setMockMethodCallHandler(youtube, null);
    await music.delete(recursive: true);
    await temp.delete(recursive: true);
  });

  List<File> files(Directory dir) =>
      dir.listSync(recursive: true).whereType<File>().toList();

  group('cancelling a download through the backend', () {
    late List<String> asked;

    MusicDiscoveryService service(
      Future<http.StreamedResponse> Function(http.BaseRequest request) audio, {
      Future<void>? resolved,
    }) {
      asked = [];
      return MusicDiscoveryService(
        keys: () => DiscoverKeys(),
        musicFolder: () => music.path,
        audioQuery: OnAudioQuery(),
        findOnPhone: false,
        client: MockClient.streaming((request, _) async {
          asked.add(request.url.path);
          if (request.url.path == '/api/resolve') {
            await resolved;
            return _json({'link': _link});
          }
          return audio(request);
        }),
      );
    }

    test('while finding the song', () async {
      final answer = Completer<void>();
      final errors = <String>[];
      final discovery = service(
        (_) async => _bytes(_data(100)),
        resolved: answer.future,
      );
      final result = discovery.downloadTrack(_track, onError: errors.add);
      await _until(() => asked.isNotEmpty);

      expect(discovery.cancelDownload(_key), isTrue);
      expect(discovery.isDownloading(_key), isFalse);
      // It ends without waiting for the answer.
      expect(await result, DownloadResult.cancelled);
      answer.complete();
      await pumpEventQueue();

      expect(asked, ['/api/resolve']);
      expect(errors, isEmpty);
      expect(files(music), isEmpty);
      expect(discovery.isDownloaded(_key), isFalse);
    });

    test('before anything has started', () async {
      final discovery = service((_) async => _bytes(_data(100)));
      final result = discovery.downloadTrack(_track);
      expect(discovery.cancelDownload(_key), isTrue);
      expect(await result, DownloadResult.cancelled);
      expect(asked, isEmpty);
    });

    test('mid-transfer removes the partial file', () async {
      final started = Completer<void>();
      final errors = <String>[];
      final discovery = service((r) async => _stall(r, _data(500)));
      final result = discovery.downloadTrack(
        _track,
        onError: errors.add,
        onProgress: (_, _) {
          if (!started.isCompleted) started.complete();
        },
      );
      await started.future;

      expect(discovery.cancelDownload(_key), isTrue);
      expect(await result, DownloadResult.cancelled);
      expect(files(music), isEmpty);
      expect(errors, isEmpty);
      expect(discovery.isDownloaded(_key), isFalse);
      // No retry, fallback or link check.
      expect(asked, ['/api/resolve', '/song.mp3']);
    });

    test('while waiting for the cover removes the file', () async {
      final complete = Completer<void>();
      final discovery = service((_) async => _bytes(_data(500)));
      final result = discovery.downloadTrack(
        _track,
        coverUrl: Completer<String?>().future,
        onProgress: (received, total) {
          if (received == total) complete.complete();
        },
      );
      await complete.future;

      expect(discovery.cancelDownload(_key), isTrue);
      expect(await result, DownloadResult.cancelled);
      expect(files(music), isEmpty);
      expect(discovery.isDownloaded(_key), isFalse);
    });

    test('then downloading the same song again works', () async {
      final data = _data(500);
      var attempts = 0;
      final started = Completer<void>();
      final discovery = service(
        (r) async => attempts++ == 0 ? _stall(r, _data(20)) : _bytes(data),
      );
      final first = discovery.downloadTrack(
        _track,
        onProgress: (_, _) {
          if (!started.isCompleted) started.complete();
        },
      );
      await started.future;

      discovery.cancelDownload(_key);
      // At once, while the first one is still tidying up.
      final second = discovery.downloadTrack(_track);
      expect(discovery.isDownloading(_key), isTrue);

      expect(await first, DownloadResult.cancelled);
      expect(await second, DownloadResult.success);
      expect(discovery.isDownloaded(_key), isTrue);
      expect(await files(music).single.readAsBytes(), data);
    });

    test('once the file is saved is too late', () async {
      final discovery = service((_) async => _bytes(_data(500)));
      bool? cancelled;
      messenger.setMockMethodCallHandler(media, (call) async {
        cancelled = discovery.cancelDownload(_key);
        return true;
      });
      expect(await discovery.downloadTrack(_track), DownloadResult.success);
      expect(cancelled, isFalse);
      expect(discovery.isDownloaded(_key), isTrue);
      expect(files(music), hasLength(1));
    });
  });

  group('cancelling a download on the phone', () {
    late List<MethodCall> calls;
    late List<http.BaseRequest> requests;

    MusicDiscoveryService service({
      required bool downloadInDart,
      required Future<Object?> Function(MethodCall call) native,
    }) {
      calls = [];
      requests = [];
      messenger.setMockMethodCallHandler(youtube, (call) {
        calls.add(call);
        return native(call);
      });
      final client = MockClient.streaming((request, _) async {
        requests.add(request);
        // The first range arrives, the others stall.
        final range = request.headers['Range']!;
        return range.startsWith('bytes=0-')
            ? _bytes(_data(1024 * 1024), 206)
            : _hang(request);
      });
      return MusicDiscoveryService(
        keys: () => DiscoverKeys(),
        musicFolder: () => music.path,
        audioQuery: OnAudioQuery(),
        client: client,
        findOnPhone: true,
        backendFallback: true,
        tempDirectory: () async => temp,
        youtube: YouTubeNative(
          channel: youtube,
          client: client,
          searchAndDownloadHere: downloadInDart,
        ),
      );
    }

    const audio = {
      'videoId': _videoId,
      'url': 'https://rr1.googlevideo.com/videoplayback',
      'contentLength': 2500000,
      'post': false,
    };

    test('while finding the video', () async {
      final answer = Completer<Object?>();
      final discovery = service(
        downloadInDart: true,
        native: (_) => answer.future,
      );
      final result = discovery.downloadTrack(_track);
      await _until(() => calls.isNotEmpty);

      expect(discovery.cancelDownload(_key), isTrue);
      expect(await result, DownloadResult.cancelled);
      // A late failure starts no name search and no backend fallback.
      answer.completeError(PlatformException(code: 'youtube', message: 'x'));
      await pumpEventQueue();

      expect(calls, hasLength(1));
      expect(requests, isEmpty);
      expect(files(temp), isEmpty);
    });

    test('mid-transfer (downloaded in Dart)', () async {
      final errors = <String>[];
      final discovery = service(
        downloadInDart: true,
        native: (_) async => audio,
      );
      final result = discovery.downloadTrack(_track, onError: errors.add);
      await _until(() => requests.length >= 3 && files(temp).isNotEmpty);

      expect(discovery.cancelDownload(_key), isTrue);
      expect(await result, DownloadResult.cancelled);

      expect(files(temp), isEmpty);
      expect(files(music), isEmpty);
      expect(errors, isEmpty);
      expect(discovery.isDownloaded(_key), isFalse);
      // Only the three ranges of this file: nothing retried, no backend.
      expect(requests.map((r) => r.url.host).toSet(), {'rr1.googlevideo.com'});
      expect(requests, hasLength(3));
    });

    test('mid-transfer (downloaded natively), then again', () async {
      final transfers = <String, Completer<Object?>>{};
      final discovery = service(
        downloadInDart: false,
        native: (call) async {
          final args = call.arguments as Map;
          if (call.method == 'resolve') return audio;
          if (call.method == 'download') {
            final transfer = transfers[args['id'] as String] =
                Completer<Object?>();
            return transfer.future;
          }
          if (call.method == 'cancel') {
            transfers[args['id']]!.completeError(
              PlatformException(
                code: 'cancelled',
                message: 'CancelledException: Download cancelled',
              ),
            );
          }
          return null;
        },
      );
      final errors = <String>[];
      final first = discovery.downloadTrack(_track, onError: errors.add);
      await _until(() => transfers.length == 1);
      discovery.cancelDownload(_key);
      final second = discovery.downloadTrack(_track, onError: errors.add);
      expect(await first, DownloadResult.cancelled);
      await _until(() => transfers.length == 2);

      // Each download has its own id, and only the first was cancelled.
      final cancels = calls.where((c) => c.method == 'cancel').toList();
      expect(cancels, hasLength(1));
      expect((cancels.single.arguments as Map)['id'], transfers.keys.first);
      expect(discovery.isDownloading(_key), isTrue);

      discovery.cancelDownload(_key);
      expect(await second, DownloadResult.cancelled);
      expect(errors, isEmpty);
      expect(requests, isEmpty);
    });
  });

  group('the Discover screen', () {
    late Completer<void> resolved;
    late List<String> asked;

    Future<void> open(WidgetTester tester) async {
      resolved = Completer<void>();
      asked = [];
      final client = MockClient((request) async {
        asked.add(request.url.path);
        if (request.url.path == '/api/tracks') {
          return http.Response(
            jsonEncode({
              'tracks': {
                'track': [
                  {
                    'name': 'Enemy',
                    'artist': {'name': 'Imagine Dragons'},
                  },
                ],
              },
            }),
            200,
          );
        }
        await resolved.future;
        return http.Response(
          jsonEncode(
            request.url.path == '/api/video'
                ? {
                    'items': [
                      {
                        'id': {'videoId': _videoId},
                      },
                    ],
                  }
                : {'link': _link},
          ),
          200,
        );
      });
      final discovery = MusicDiscoveryService(
        keys: () => DiscoverKeys(),
        musicFolder: () => music.path,
        audioQuery: OnAudioQuery(),
        client: client,
        findOnPhone: false,
      );
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            musicDiscoveryServiceProvider.overrideWithValue(discovery),
            coverLookupProvider.overrideWithValue(
              CoverLookup(
                client: MockClient((_) async => http.Response('', 404)),
              ),
            ),
            librarySongsProvider.overrideWith((ref) => <SongModel>[]),
          ],
          child: MaterialApp(
            home: DiscoverScreen(
              onNavigateToPlayer: () => fail('opened the player'),
            ),
          ),
        ),
      );
      // The list loads, then each card slides in: a delay, then the frames
      // of the animation. Until it ends the row is partly off screen.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('a cancelled load shows nothing and can start again', (
      tester,
    ) async {
      await open(tester);
      final play = find.byIcon(Icons.play_circle_fill);

      await tester.tap(play);
      await tester.pump();
      expect(find.byTooltip('Cancel'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pump();
      expect(find.byTooltip('Cancel'), findsNothing);
      expect(play, findsOneWidget);

      // Started again, then the first answer arrives.
      await tester.tap(play);
      await tester.pump();
      await tester.tap(find.byTooltip('Cancel'));
      resolved.complete();
      await tester.pump(const Duration(seconds: 3));

      // Without the cancel this would fail for want of an audio service.
      expect(find.byType(SnackBar), findsNothing);
      expect(play, findsOneWidget);
    });

    testWidgets('a cancelled download says so and can start again', (
      tester,
    ) async {
      await open(tester);
      final download = find.byTooltip('Download');

      await tester.tap(download);
      await tester.pump();
      await tester.tap(find.byTooltip('Cancel download'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Download cancelled'), findsOneWidget);
      expect(download, findsOneWidget);

      await tester.tap(download);
      await tester.pump();
      expect(find.byTooltip('Cancel download'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel download'));
      resolved.complete();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(asked, isNot(contains('/song.mp3')));
    });
  });
}
