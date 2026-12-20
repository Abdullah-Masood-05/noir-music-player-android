// The lyrics model: current line lookup, timing offsets, the footer text, the
// request budget and the cache key. Ported from the desktop app's `mod.rs`
// tests.

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/lyrics/lyrics_model.dart';

LyricLine line(int ms, String text) =>
    LyricLine(time: Duration(milliseconds: ms), text: text);

Lyrics synced(List<LyricLine> lines) =>
    Lyrics(lines: lines, synced: true, source: LyricsSource.lrclib);

void main() {
  test('the current line is the last one at or before the position', () {
    final lines = [
      line(1000, 'a'),
      line(2000, 'b'),
      line(2000, 'c'),
      line(5000, 'd'),
    ];
    int? at(int ms) => currentIndex(lines, Duration(milliseconds: ms));
    expect(at(0), isNull);
    expect(at(999), isNull);
    expect(at(1000), 0);
    expect(at(1999), 0);
    expect(at(2000), 2);
    expect(at(4999), 2);
    expect(at(5000), 3);
    expect(at(9999999), 3);
    expect(currentIndex(const [], const Duration(seconds: 1)), isNull);
  });

  test('the offset shifts the position and never underflows', () {
    final lyrics = synced([line(1000, 'a'), line(2000, 'b')]);
    int? at(int ms, int offset) =>
        lyrics.currentLine(Duration(milliseconds: ms), offset);
    expect(at(1500, 0), 0);
    // Positive: lyrics come sooner.
    expect(at(1500, 500), 1);
    // Negative: lyrics come later.
    expect(at(2200, -500), 0);
    expect(at(100, -500), isNull);
    expect(at(0, -2147483648), isNull);
    expect(at(0, 2147483647), 1);
  });

  test('a tap seeks to the line time minus the offset', () {
    final lyrics = synced([line(1000, 'a'), line(2000, 'b')]);
    int? at(int i, int offset) =>
        lyrics.startPosition(i, offset)?.inMilliseconds;
    expect(at(1, 0), 2000);
    expect(at(1, 500), 1500);
    expect(at(1, -500), 2500);
    expect(at(0, 5000), 0);
    expect(at(2, 0), isNull);
    expect(at(-1, 0), isNull);
    // Seeking there makes that line the current one.
    for (final offset in [-500, 0, 500]) {
      final position = lyrics.startPosition(1, offset)!;
      expect(lyrics.currentLine(position, offset), 1);
    }
  });

  test('plain lyrics have no current line or seek target', () {
    const plain = Lyrics(
      lines: [LyricLine(text: 'one'), LyricLine(text: 'two')],
      synced: false,
      source: LyricsSource.lrclib,
    );
    expect(plain.currentLine(const Duration(seconds: 10), 0), isNull);
    expect(plain.startPosition(0, 0), isNull);
  });

  test('attribution names the source', () {
    var lyrics = synced([line(0, 'a')]);
    expect(lyrics.attribution, 'LRCLIB');
    Lyrics from(LyricsSource source, [String? credit]) => Lyrics(
      lines: lyrics.lines,
      synced: true,
      source: source,
      credit: credit,
    );
    lyrics = from(LyricsSource.youtubeMusic);
    expect(lyrics.attribution, 'YouTube Music');
    lyrics = from(LyricsSource.youtubeMusic, 'Musixmatch');
    expect(lyrics.attribution, 'YouTube Music · Musixmatch');
    expect(from(LyricsSource.embedded).attribution, 'Embedded');
    expect(from(LyricsSource.localLrc).attribution, 'Local .lrc');
    expect(from(LyricsSource.localTxt).attribution, 'Local .txt');
  });

  test('the budget runs out after five requests', () {
    final budget = RequestBudget();
    expect(List.generate(maxLyricsRequests, (_) => budget.take()), [
      true,
      true,
      true,
      true,
      true,
    ]);
    expect(budget.take(), isFalse);
    expect(budget.take(), isFalse);
  });

  test('the key ignores noise in the tags but not the song or its length', () {
    LyricsQuery query(String title, String artist, int secs) => LyricsQuery(
      path: 'x.mp3',
      title: title,
      artist: artist,
      duration: Duration(seconds: secs),
    );
    final plain = query('End Of Beginning', 'Djo', 159).key;
    expect(plain, 'djo|end of beginning|159');
    expect(
      query('Djo - End Of Beginning (Lyrics)', 'Unknown Artist', 159).key,
      plain,
    );
    expect(query('End Of Beginning', 'Djo', 200).key, isNot(plain));
    expect(query('Another', 'Djo', 159).key, isNot(plain));
    // Whole seconds, rounded.
    final rounded = LyricsQuery(
      title: 'End Of Beginning',
      artist: 'Djo',
      duration: const Duration(milliseconds: 158600),
    );
    expect(rounded.key, plain);
  });

  test('the search box starts as the cleaned "Artist - Title"', () {
    const query = LyricsQuery(
      title: '03 - Shiraz Uppal - Behka Re (Jawani Phir Nahi Ani 2).mp3',
      artist: '<unknown>',
      duration: Duration(seconds: 200),
    );
    expect(
      query.suggestedSearch,
      'Shiraz Uppal - Behka Re (Jawani Phir Nahi Ani 2)',
    );
    const noArtist = LyricsQuery(
      title: 'Hello',
      artist: '',
      duration: Duration(seconds: 1),
    );
    expect(noArtist.suggestedSearch, 'Hello');
  });

  test('lyrics survive their JSON form', () {
    final original = Lyrics(
      lines: [line(1500, 'a'), line(0, '')],
      synced: true,
      source: LyricsSource.youtubeMusic,
      credit: 'Musixmatch',
    );
    expect(Lyrics.fromJson(original.toJson()), original);
    const plain = Lyrics(
      lines: [LyricLine(text: 'x')],
      synced: false,
      source: LyricsSource.embedded,
    );
    expect(Lyrics.fromJson(plain.toJson()), plain);
    expect(Lyrics.fromJson(null), isNull);
    expect(Lyrics.fromJson({'lines': 'x'}), isNull);
    expect(
      Lyrics.fromJson({'lines': [], 'synced': true, 'source': 'nowhere'}),
      isNull,
    );
  });
}
