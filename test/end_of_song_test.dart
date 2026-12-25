import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;
import 'package:noir_player/core/services/end_of_song.dart';
import 'package:noir_player/core/services/play_queue.dart';

QueueSong _song(String id) => QueueSong(id: id, title: id, artist: 'a');

void main() {
  /// A queue playing the first of [context] songs.
  PlayQueue playing(List<String> context) =>
      PlayQueue()..startContext([for (final id in context) _song(id)], 0);

  /// The decision when the current song of [queue] ends by itself.
  bool stops(PlayQueue queue, LoopMode mode) {
    final order = queue.playOrder;
    final at = order.indexWhere((e) => e.uid == queue.current!.uid);
    return stopsAfterSong(
      mode,
      queued: queue.manual,
      nextUid: at + 1 < order.length ? order[at + 1].uid : null,
    );
  }

  group('queue off (nothing is ever queued by hand)', () {
    test('repeat off stops, with or without a next song', () {
      expect(stopsAfterSong(LoopMode.off, nextUid: 2), isTrue);
      expect(stopsAfterSong(LoopMode.off), isTrue);
    });

    test('repeat one and repeat all carry on', () {
      for (final mode in [LoopMode.one, LoopMode.all]) {
        expect(stopsAfterSong(mode, nextUid: 2), isFalse);
        expect(stopsAfterSong(mode), isFalse);
      }
    });
  });

  group('Spotify-style queue', () {
    test('repeat off stops before the next context song', () {
      expect(stops(playing(['a', 'b']), LoopMode.off), isTrue);
    });

    test('repeat off stops after a single song', () {
      expect(stops(playing(['a']), LoopMode.off), isTrue);
    });

    test('repeat off plays the songs queued by hand, then stops', () {
      final queue = playing(['a', 'b'])
        ..enqueue([_song('x'), _song('y')], next: false);

      expect(stops(queue, LoopMode.off), isFalse);
      queue.onPlayed(queue.manual.first.uid); // x
      expect(stops(queue, LoopMode.off), isFalse);
      queue.onPlayed(queue.manual.first.uid); // y
      expect(stops(queue, LoopMode.off), isTrue);
    });

    test('a song queued after a single song still plays', () {
      final queue = playing(['a'])..enqueue([_song('x')], next: true);
      expect(stops(queue, LoopMode.off), isFalse);
    });

    test('a queued song removed again no longer keeps playback going', () {
      final queue = playing(['a', 'b'])..enqueue([_song('x')], next: true);
      queue.remove({queue.manual.first.uid});
      expect(stops(queue, LoopMode.off), isTrue);
    });

    test('repeat one and repeat all carry on', () {
      expect(stops(playing(['a', 'b']), LoopMode.one), isFalse);
      expect(stops(playing(['a', 'b']), LoopMode.all), isFalse);
    });
  });
}
