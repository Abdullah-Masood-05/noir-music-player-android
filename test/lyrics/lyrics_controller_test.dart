// The lyrics state: lookups start only while the panel is open, a result for a
// song that has since changed is dropped, and the current line is watched
// through `select` so it changes only when the line does.

import 'dart:async';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noir_player/core/lyrics/lyrics_cache.dart';
import 'package:noir_player/core/lyrics/lyrics_service.dart';
import 'package:noir_player/core/state/lyrics.dart';
import 'package:noir_player/core/state/playback.dart';
import 'package:noir_player/core/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

const record =
    '{"trackName":"Song","artistName":"Artist","duration":100,"plainLyrics":"x","syncedLyrics":"[00:01.00]one\\n[00:05.00]two\\n[00:09.00]three"}';

MediaItem item(String id, String title) => MediaItem(
  id: id,
  title: title,
  artist: 'Artist',
  duration: const Duration(seconds: 100),
);

Future<void> pump() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late StreamController<MediaItem?> items;
  late StreamController<Duration> positions;
  late List<String> asked;
  late Map<String, Completer<http.Response>> pending;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    items = StreamController<MediaItem?>.broadcast();
    positions = StreamController<Duration>.broadcast();
    asked = [];
    pending = {};
    final service = LyricsService(
      client: MockClient((request) async {
        if (request.url.path != '/api/get') {
          return http.Response('[]', 200);
        }
        final title = request.url.queryParameters['track_name']!;
        asked.add(title);
        final hold = pending[title];
        if (hold != null) return hold.future;
        return http.Response(record, 200);
      }),
      loadCache: () async => LyricsCache.inMemory(),
      embeddedReader: (_) async => null,
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        lyricsServiceProvider.overrideWithValue(service),
        mediaItemProvider.overrideWith((ref) => items.stream),
        positionProvider.overrideWith((ref) => positions.stream),
      ],
    );
    // Keep the stream providers alive and subscribed.
    container.listen(mediaItemProvider, (_, _) {});
    container.listen(positionProvider, (_, _) {});
    container.listen(lyricsControllerProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await items.close();
    await positions.close();
  });

  LyricsState state() => container.read(lyricsControllerProvider);

  void open() => container.read(lyricsOpenProvider.notifier).toggle();

  test('nothing is looked up while the panel is closed', () async {
    items.add(item('1', 'Song'));
    await pump();
    expect(state().status, LyricsStatus.idle);
    expect(asked, isEmpty);
  });

  test('opening the panel looks up the playing song', () async {
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    expect(state().status, LyricsStatus.ready);
    expect(state().lyrics!.synced, isTrue);
    expect(state().mediaId, '1');
    expect(asked, ['Song']);
  });

  test('a new song is looked up while the panel stays open', () async {
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    items.add(item('2', 'Other'));
    await pump();
    expect(state().mediaId, '2');
    expect(state().status, LyricsStatus.ready);
    expect(asked, ['Song', 'Other']);
  });

  test('a song change while closed forgets the old lyrics', () async {
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    expect(state().status, LyricsStatus.ready);
    open(); // closes
    items.add(item('2', 'Other'));
    await pump();
    expect(state().status, LyricsStatus.idle);
    expect(state().lyrics, isNull);
    expect(asked, ['Song']);
    open();
    await pump();
    expect(state().mediaId, '2');
    expect(asked, ['Song', 'Other']);
  });

  test('a result for a song that has since changed is dropped', () async {
    pending['Slow'] = Completer<http.Response>();
    items.add(item('1', 'Slow'));
    await pump();
    open();
    await pump();
    expect(state().status, LyricsStatus.loading);

    items.add(item('2', 'Fast'));
    await pump();
    expect(state().mediaId, '2');
    expect(state().status, LyricsStatus.ready);

    // The old song's answer arrives late and changes nothing.
    pending['Slow']!.complete(http.Response(record, 200));
    await pump();
    expect(state().mediaId, '2');
    expect(state().status, LyricsStatus.ready);
  });

  test('the offset is kept and moves the current line', () async {
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    final controller = container.read(lyricsControllerProvider.notifier);
    final seen = <int?>[];
    container.listen<int?>(
      lyricsCurrentLineProvider,
      (_, next) => seen.add(next),
      fireImmediately: true,
    );
    positions.add(const Duration(milliseconds: 4600));
    await pump();
    expect(seen.last, 0);
    // 0.5 s sooner: 4.6 s now reads as 5.1 s, the second line.
    await controller.nudgeOffset(500);
    await pump();
    expect(state().offsetMs, 500);
    expect(seen.last, 1);
    await controller.setOffset(99999);
    await pump();
    expect(state().offsetMs, 30000);
    expect(seen.last, 2);
    await controller.setOffset(0);
    await pump();
    expect(seen.last, 0);
  });

  test('the current line changes only when the line does', () async {
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    final seen = <int?>[];
    container.listen<int?>(
      lyricsCurrentLineProvider,
      (_, next) => seen.add(next),
      fireImmediately: true,
    );
    for (final ms in [100, 500, 1000, 1200, 2000, 4999, 5000, 5100, 8999, 9000]) {
      positions.add(Duration(milliseconds: ms));
      await pump();
    }
    expect(seen, [null, 0, 1, 2]);
  });

  test('Online lyrics off asks nothing', () async {
    await container.read(settingsProvider.notifier).setOnlineLyrics(false);
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    expect(state().status, LyricsStatus.notFound);
    expect(asked, isEmpty);
  });

  test('choosing "no lyrics" and using automatic', () async {
    items.add(item('1', 'Song'));
    await pump();
    open();
    await pump();
    final controller = container.read(lyricsControllerProvider.notifier);
    await controller.markNoLyrics();
    expect(state().status, LyricsStatus.notFound);
    controller.retry(forget: true);
    await pump();
    expect(state().status, LyricsStatus.ready);
  });
}
