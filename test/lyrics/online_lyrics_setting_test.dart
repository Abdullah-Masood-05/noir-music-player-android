// The Online lyrics setting: default, persistence and copyWith. And the video
// id a Discover stream carries so its lyrics can be found without a search.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/services/play_queue.dart';
import 'package:noir_player/core/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _container(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final instance = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(instance)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('is on by default', () async {
    final c = await _container({});
    expect(c.read(settingsProvider).onlineLyrics, isTrue);
    expect(const AppSettings().onlineLyrics, isTrue);
  });

  test('is saved and read back', () async {
    final c = await _container({});
    await c.read(settingsProvider.notifier).setOnlineLyrics(false);
    expect(c.read(settingsProvider).onlineLyrics, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('settings.onlineLyrics'), isFalse);

    final reopened = await _container({'settings.onlineLyrics': false});
    expect(reopened.read(settingsProvider).onlineLyrics, isFalse);
  });

  test('copyWith changes only this setting', () {
    final off = const AppSettings().copyWith(onlineLyrics: false);
    expect(off.onlineLyrics, isFalse);
    expect(off.spotifyQueue, const AppSettings().spotifyQueue);
    expect(off.copyWith(resumeLastSong: false).onlineLyrics, isFalse);
  });

  test('a queued song keeps its video id through JSON', () {
    const song = QueueSong(
      id: 'discover:x',
      title: 'Enemy',
      artist: 'Imagine Dragons',
      videoId: 'dDRPzSM8SYs',
    );
    expect(song.toJson()['videoId'], 'dDRPzSM8SYs');
    expect(QueueSong.fromJson(song.toJson())!.videoId, 'dDRPzSM8SYs');
    const local = QueueSong(id: '1', title: 'x', artist: 'y');
    expect(local.toJson().containsKey('videoId'), isFalse);
    expect(QueueSong.fromJson(local.toJson())!.videoId, isNull);
  });
}
