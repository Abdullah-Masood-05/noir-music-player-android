// The lyrics cache: hits, misses, expiry, eviction, offsets, the file format
// and the rule that failures are never stored. Ported from the desktop app's
// `cache.rs` tests.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/lyrics/lyrics_cache.dart';
import 'package:noir_player/core/lyrics/lyrics_model.dart';

StoredLyrics found() => const StoredFound(
  Lyrics(
    lines: [LyricLine(text: 'hello'), LyricLine(text: 'world')],
    synced: false,
    source: LyricsSource.lrclib,
  ),
);

void main() {
  test('found lyrics and instrumentals never expire', () {
    final cache = LyricsCache.inMemory()
      ..put('a', found(), pinned: false, now: 1000)
      ..put('b', const StoredInstrumental(), pinned: false, now: 1000);
    const year = 1000 + 365 * 24 * 3600;
    expect(cache.get('a', year), isNotNull);
    expect(cache.get('b', year), isNotNull);
  });

  test('a miss expires after a day', () {
    final cache = LyricsCache.inMemory()
      ..put('a', const StoredNotFound(), pinned: false, now: 1000);
    expect(cache.get('a', 1000), isNotNull);
    expect(cache.get('a', 1000 + notFoundTtlSeconds - 1), isNotNull);
    expect(cache.get('a', 1000 + notFoundTtlSeconds), isNull);
    // A clock that went backwards does not expire anything.
    expect(cache.get('a', 10), isNotNull);
  });

  test('the miss window is 24 hours', () {
    expect(notFoundTtlSeconds, 24 * 60 * 60);
  });

  test('a miss the user chose does not expire', () {
    final cache = LyricsCache.inMemory()
      ..put('a', const StoredNotFound(), pinned: true, now: 1000);
    expect(cache.get('a', 1000 + 10 * notFoundTtlSeconds), isNotNull);
  });

  test('failed lookups are not storable', () {
    expect(StoredLyrics.fromOutcome(const LyricsUnavailable()), isNull);
    expect(
      StoredLyrics.fromOutcome(const LyricsNotFound()),
      isA<StoredNotFound>(),
    );
    expect(
      StoredLyrics.fromOutcome(const LyricsInstrumental()),
      isA<StoredInstrumental>(),
    );
  });

  test('offsets are kept per song and zero is forgotten', () {
    final cache = LyricsCache.inMemory();
    expect(cache.offset('a'), 0);
    cache.setOffset('a', -500);
    cache.setOffset('b', 1500);
    expect(cache.offset('a'), -500);
    expect(cache.offset('b'), 1500);
    cache.setOffset('a', 0);
    expect(cache.offset('a'), 0);
    expect(cache.offset('b'), 1500);
  });

  test('remove forgets a pinned choice', () {
    final cache = LyricsCache.inMemory()
      ..put('a', found(), pinned: true, now: 1);
    cache.remove('a');
    expect(cache.get('a', 2), isNull);
  });

  test('the oldest unpinned entries are evicted first', () {
    final cache = LyricsCache.inMemory()
      ..put('mine', const StoredNotFound(), pinned: true, now: 0);
    for (var i = 0; i < maxCacheEntries; i++) {
      cache.put('k$i', found(), pinned: false, now: 1 + i);
    }
    expect(cache.length, maxCacheEntries);
    expect(cache.get('mine', 5), isNotNull);
    expect(cache.get('k0', 5), isNull);
    expect(cache.get('k${maxCacheEntries - 1}', 5), isNotNull);
  });

  group('on disk', () {
    late Directory dir;
    late File file;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('noir-lyrics-cache');
      file = File('${dir.path}/nested/lyrics-cache.json');
    });

    tearDown(() => dir.delete(recursive: true));

    test('the file round trips and no temporary file is left', () async {
      final cache = await LyricsCache.load(file);
      expect(cache.length, 0);
      cache.put('song', found(), pinned: false, now: 42);
      cache.setOffset('song', 250);
      await cache.flush();
      expect(File('${file.path}.tmp').existsSync(), isFalse);

      final reloaded = await LyricsCache.load(file);
      final entry = reloaded.get('song', 43)!;
      expect(entry.at, 42);
      expect(entry.pinned, isFalse);
      expect(entry.result, found());
      expect(reloaded.offset('song'), 250);
    });

    test('writes in a row all land', () async {
      final cache = await LyricsCache.load(file);
      for (var i = 0; i < 20; i++) {
        cache.put('k$i', found(), pinned: false, now: i);
      }
      await cache.flush();
      expect((await LyricsCache.load(file)).length, 20);
    });

    test('bad files are ignored', () async {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('{ not json');
      expect((await LyricsCache.load(file)).length, 0);
      file.writeAsStringSync('{"version":99,"entries":{}}');
      expect((await LyricsCache.load(file)).length, 0);
      // Unknown fields and a missing section are tolerated.
      file.writeAsStringSync('{"version":1,"future":true}');
      expect((await LyricsCache.load(file)).length, 0);
    });

    test('one odd entry does not spoil the rest', () async {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'entries': {
            'good': {
              'at': 1,
              'result': {'kind': 'notFound'},
            },
            'bad': {'at': 'x'},
            'worse': 5,
          },
          'offsets': {'good': 100, 'bad': 'x', 'zero': 0},
        }),
      );
      final cache = await LyricsCache.load(file);
      expect(cache.length, 1);
      expect(cache.get('good', 2)!.result, isA<StoredNotFound>());
      expect(cache.offset('good'), 100);
      expect(cache.offset('bad'), 0);
    });
  });
}
