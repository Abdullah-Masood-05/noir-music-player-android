// The Spotify-style queue setting: default, persistence and copyWith.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
    expect(c.read(settingsProvider).spotifyQueue, isTrue);
    expect(const AppSettings().spotifyQueue, isTrue);
  });

  test('is saved and read back', () async {
    final c = await _container({});
    await c.read(settingsProvider.notifier).setSpotifyQueue(false);
    expect(c.read(settingsProvider).spotifyQueue, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('settings.spotifyQueue'), isFalse);

    final reopened = await _container({'settings.spotifyQueue': false});
    expect(reopened.read(settingsProvider).spotifyQueue, isFalse);
  });

  test('copyWith changes only this setting', () {
    final off = const AppSettings().copyWith(spotifyQueue: false);
    expect(off.spotifyQueue, isFalse);
    expect(off.resumeAfterCall, const AppSettings().resumeAfterCall);
    expect(off.copyWith(resumeLastSong: false).spotifyQueue, isFalse);
  });
}
