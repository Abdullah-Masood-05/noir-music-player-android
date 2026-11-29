// Unit tests for the Spotify-style queue rules (no audio player involved).

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/services/play_queue.dart';

QueueSong song(String id) => QueueSong(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  path: '/m/$id.mp3',
  durationMs: 1000,
);

List<String> ids(Iterable<QueueEntry> entries) => [
  for (final e in entries) e.song.id,
];

/// A queue playing the context [a, b, c, d] from [start].
PlayQueue started({int start = 0, bool shuffle = false, int seed = 1}) {
  final queue = PlayQueue(random: Random(seed));
  queue.startContext(
    [song('a'), song('b'), song('c'), song('d')],
    start,
    shuffle: shuffle,
    label: 'Album',
  );
  return queue;
}

int uidOf(PlayQueue queue, String id) =>
    queue.playOrder.firstWhere((e) => e.song.id == id).uid;

void main() {
  group('adding songs', () {
    test('Play next goes to the top, Add to queue to the end', () {
      final q = started();
      q.enqueue([song('x')], next: false);
      q.enqueue([song('y')], next: false);
      q.enqueue([song('z')], next: true);
      expect(ids(q.manual), ['z', 'x', 'y']);
      expect(ids(q.playOrder), ['a', 'z', 'x', 'y', 'b', 'c', 'd']);
      expect(q.current?.song.id, 'a');
    });

    test('several songs added next keep their own order', () {
      final q = started();
      q.enqueue([song('x')], next: false);
      q.enqueue([song('y'), song('z')], next: true);
      expect(ids(q.manual), ['y', 'z', 'x']);
    });

    test('manual songs come after the song playing, mid-context', () {
      final q = started(start: 2);
      q.enqueue([song('x')], next: false);
      expect(ids(q.playOrder), ['a', 'b', 'c', 'x', 'd']);
    });

    test('the same song can be queued twice', () {
      final q = started();
      q.enqueue([song('a')], next: false);
      q.enqueue([song('a')], next: false);
      expect(ids(q.manual), ['a', 'a']);
      expect(q.manual[0].uid, isNot(q.manual[1].uid));
    });
  });

  group('playing through the queue', () {
    test('a queued song leaves the queue once playback moves past it', () {
      final q = started();
      q.enqueue([song('x'), song('y')], next: false);
      final x = uidOf(q, 'x');
      final y = uidOf(q, 'y');
      final b = uidOf(q, 'b');

      expect(q.onPlayed(x), isTrue);
      expect(q.current?.song.id, 'x');
      expect(ids(q.manual), ['y']);
      // Still listed while it plays, so the player keeps it in its playlist.
      expect(ids(q.playOrder), ['a', 'x', 'y', 'b', 'c', 'd']);

      expect(q.onPlayed(y), isTrue);
      expect(ids(q.playOrder), ['a', 'y', 'b', 'c', 'd']);

      expect(q.onPlayed(b), isTrue);
      expect(q.current?.song.id, 'b');
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd']);
      expect(q.manual, isEmpty);
    });

    test('reporting the song already playing changes nothing', () {
      final q = started();
      expect(q.onPlayed(uidOf(q, 'a')), isFalse);
      expect(q.onPlayed(9999), isFalse);
    });

    test('jumping to a queued song keeps the queued songs above it', () {
      final q = started();
      q.enqueue([song('x'), song('y'), song('z')], next: false);
      expect(q.onPlayed(uidOf(q, 'y')), isTrue);
      expect(q.current?.song.id, 'y');
      expect(ids(q.manual), ['x', 'z']);
      expect(ids(q.playOrder), ['a', 'y', 'x', 'z', 'b', 'c', 'd']);
    });

    test('jumping to a context song keeps the queue to play next', () {
      final q = started();
      q.enqueue([song('x')], next: false);
      expect(q.onPlayed(uidOf(q, 'c')), isTrue);
      expect(q.current?.song.id, 'c');
      expect(ids(q.playOrder), ['a', 'b', 'c', 'x', 'd']);
    });

    test('going back from a queued song returns to the context song', () {
      final q = started(start: 1);
      q.enqueue([song('x')], next: false);
      q.onPlayed(uidOf(q, 'x'));
      expect(q.onPlayed(uidOf(q, 'b')), isTrue);
      expect(q.current?.song.id, 'b');
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd']);
    });

    test('a queued song played once is gone when the loop comes round', () {
      final q = started(start: 3);
      q.enqueue([song('x')], next: false);
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd', 'x']);
      q.onPlayed(uidOf(q, 'x'));
      // Repeat all wraps to the first entry of the play order.
      q.onPlayed(uidOf(q, 'a'));
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd']);
    });
  });

  group('editing', () {
    test('clear queue removes only the manual songs', () {
      final q = started(start: 1);
      q.enqueue([song('x'), song('y')], next: false);
      q.clearManual();
      expect(q.manual, isEmpty);
      expect(q.current?.song.id, 'b');
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd']);
    });

    test('remove takes upcoming songs out of either section', () {
      final q = started();
      q.enqueue([song('x'), song('y')], next: false);
      final changed = q.remove({uidOf(q, 'y'), uidOf(q, 'c')});
      expect(changed, isTrue);
      expect(ids(q.playOrder), ['a', 'x', 'b', 'd']);
    });

    test('the playing song and played songs cannot be removed', () {
      final q = started(start: 2);
      expect(q.remove({uidOf(q, 'c'), uidOf(q, 'a')}), isFalse);
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd']);
    });

    test('move reorders the manual queue', () {
      final q = started();
      q.enqueue([song('x'), song('y'), song('z')], next: false);
      q.moveManual(2, 0);
      expect(ids(q.manual), ['z', 'x', 'y']);
      q.moveManual(0, 1);
      expect(ids(q.manual), ['x', 'z', 'y']);
    });

    test('move reorders the upcoming context songs', () {
      final q = started();
      q.moveUpcoming(2, 0); // d to the front of b, c, d
      expect(ids(q.upcoming), ['d', 'b', 'c']);
      expect(ids(q.playOrder), ['a', 'd', 'b', 'c']);
    });

    test('move up puts the chosen songs on top, in screen order', () {
      final q = started();
      q.enqueue([song('x'), song('y'), song('z')], next: false);
      final moved = q.moveToTop({uidOf(q, 'z'), uidOf(q, 'y')});
      expect(moved, isTrue);
      expect(ids(q.manual), ['y', 'z', 'x']);
    });

    test('move up turns context songs into queued songs', () {
      final q = started();
      q.enqueue([song('x')], next: false);
      q.moveToTop({uidOf(q, 'd')});
      expect(ids(q.manual), ['d', 'x']);
      expect(ids(q.upcoming), ['b', 'c']);
      expect(ids(q.playOrder), ['a', 'd', 'x', 'b', 'c']);
    });
  });

  group('new context', () {
    test('keeps the manual queue after the newly started song', () {
      final q = started();
      q.enqueue([song('x'), song('y')], next: false);
      q.onPlayed(uidOf(q, 'x'));
      q.startContext([song('p'), song('q'), song('r')], 1, label: 'Mix');
      expect(q.current?.song.id, 'q');
      expect(q.label, 'Mix');
      expect(ids(q.playOrder), ['p', 'q', 'y', 'r']);
    });

    test('clearing the context keeps the manual queue', () {
      final q = started();
      q.enqueue([song('x')], next: false);
      q.clearContext();
      expect(q.current, isNull);
      expect(ids(q.manual), ['x']);
    });
  });

  group('shuffle', () {
    test('only shuffles the context; manual songs stay first', () {
      final q = started(start: 1);
      q.enqueue([song('x'), song('y'), song('z')], next: false);
      q.setShuffle(true);
      final order = ids(q.playOrder);
      expect(order.first, 'b'); // the song playing stays first
      expect(order.sublist(1, 4), ['x', 'y', 'z']);
      expect(order.sublist(4).toSet(), {'a', 'c', 'd'});
      expect(q.current?.song.id, 'b');
    });

    test('turning it off restores the original order around the song', () {
      final q = started(start: 1);
      q.setShuffle(true);
      q.onPlayed(q.upcoming.first.uid);
      final now = q.current!.song.id;
      q.setShuffle(false);
      expect(ids(q.playOrder), ['a', 'b', 'c', 'd']);
      expect(q.current?.song.id, now);
    });

    test('shuffling while a queued song plays keeps it playing', () {
      final q = started();
      q.enqueue([song('x')], next: false);
      q.onPlayed(uidOf(q, 'x'));
      q.setShuffle(true);
      expect(q.current?.song.id, 'x');
      expect(ids(q.playOrder).first, 'a');
      expect(ids(q.playOrder).toSet(), {'a', 'b', 'c', 'd', 'x'});
    });

    test('a new shuffled context starts at the chosen song', () {
      final q = PlayQueue(random: Random(3));
      q.startContext(
        [song('a'), song('b'), song('c'), song('d')],
        2,
        shuffle: true,
      );
      expect(q.shuffle, isTrue);
      expect(q.current?.song.id, 'c');
      expect(ids(q.playOrder).first, 'c');
      expect(ids(q.playOrder).toSet(), {'a', 'b', 'c', 'd'});
    });
  });

  group('adopting a loaded playlist', () {
    test('follows the order the player was playing in', () {
      final q = PlayQueue();
      q.adopt([song('a'), song('b'), song('c')], [2, 0, 1], 2, shuffle: true);
      expect(q.shuffle, isTrue);
      expect(q.current?.song.id, 'c');
      expect(ids(q.playOrder), ['c', 'a', 'b']);
      q.setShuffle(false);
      expect(ids(q.playOrder), ['a', 'b', 'c']);
      expect(q.current?.song.id, 'c');
    });
  });

  group('saving', () {
    test('round trip keeps the songs', () {
      final songs = [song('x'), song('y')];
      final back = PlayQueue.decodeSongs(PlayQueue.encodeSongs(songs));
      expect(back.map((s) => s.id), ['x', 'y']);
      expect(back.first.title, 'Song x');
      expect(back.first.path, '/m/x.mp3');
      expect(back.first.durationMs, 1000);
    });

    test('songs whose file is gone are dropped', () {
      final raw = PlayQueue.encodeSongs([song('x'), song('y'), song('z')]);
      final back = PlayQueue.decodeSongs(raw, keep: (s) => s.id != 'y');
      expect(back.map((s) => s.id), ['x', 'z']);
    });

    test('unreadable data gives an empty queue', () {
      expect(PlayQueue.decodeSongs(null), isEmpty);
      expect(PlayQueue.decodeSongs(''), isEmpty);
      expect(PlayQueue.decodeSongs('not json'), isEmpty);
      expect(PlayQueue.decodeSongs('{"a": 1}'), isEmpty);
      expect(PlayQueue.decodeSongs('[1, {"id": 3}, null]'), isEmpty);
    });

    test('a restored queue plays after the next context starts', () {
      final q = PlayQueue();
      q.restoreManual(
        PlayQueue.decodeSongs(PlayQueue.encodeSongs([song('x')])),
      );
      expect(ids(q.manual), ['x']);
      q.startContext([song('a'), song('b')], 0);
      expect(ids(q.playOrder), ['a', 'x', 'b']);
    });
  });

  group('planEdits', () {
    List<QueueEntry> entries(List<int> uids) => [
      for (final u in uids) QueueEntry(u, song('s$u')),
    ];

    /// Applies [edits] to [loaded] the way the handler does.
    List<int> apply(List<int> loaded, List<ListEdit> edits) {
      final list = List.of(loaded);
      for (final e in edits) {
        list.removeRange(e.start, e.start + e.removeCount);
        list.insertAll(e.start, [for (final x in e.insert) x.uid]);
      }
      return list;
    }

    test('nothing to do when the lists match', () {
      expect(planEdits([1, 2, 3], 1, entries([1, 2, 3])), isEmpty);
    });

    test('inserts after the song playing, leaving the ends alone', () {
      final edits = planEdits([1, 2, 3, 4], 1, entries([1, 2, 9, 3, 4]))!;
      expect(edits, hasLength(1));
      expect(edits.single.start, 2);
      expect(edits.single.removeCount, 0);
      expect([for (final e in edits.single.insert) e.uid], [9]);
    });

    test('removes after the song playing', () {
      final edits = planEdits([1, 2, 3, 4], 0, entries([1, 2, 4]))!;
      expect(edits.single.start, 2);
      expect(edits.single.removeCount, 1);
      expect(edits.single.insert, isEmpty);
    });

    test('the song playing is never removed or inserted', () {
      // Shuffling: everything around song 3 changes.
      final loaded = [1, 2, 3, 4, 5];
      final wanted = [3, 5, 1, 4, 2];
      final edits = planEdits(loaded, 2, entries(wanted))!;
      for (final e in edits) {
        expect(e.start <= 2 && 2 < e.start + e.removeCount, isFalse);
        expect(e.insert.any((x) => x.uid == 3), isFalse);
      }
      expect(apply(loaded, edits), wanted);
      // After-part first, then the part before.
      expect(edits.first.beforePivot, isFalse);
      expect(edits.last.beforePivot, isTrue);
    });

    test('the result always matches the wanted order', () {
      final loaded = [1, 2, 3, 4, 5, 6];
      final wanted = [7, 2, 3, 8, 9, 6, 4];
      expect(apply(loaded, planEdits(loaded, 2, entries(wanted))!), wanted);
    });

    test('gives nothing for a song that is not wanted', () {
      expect(planEdits([1, 2], 0, entries([2, 3])), isNull);
      expect(planEdits([1, 2], 5, entries([1, 2])), isNull);
    });
  });
}
