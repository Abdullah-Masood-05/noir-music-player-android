// The LRC reader, ported from the desktop app's `lrc.rs` tests.

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/lyrics/lrc.dart';
import 'package:noir_player/core/lyrics/lyrics_model.dart';

int ms(LyricLine line) => line.time!.inMilliseconds;

void main() {
  test('every stamp style is read', () {
    final parsed = parseLrc(
      '[00:01]a\n[01:02.5]b\n[01:03.25]c\n[02:03.456]d\n[03:04:50]e\n',
    );
    expect(parsed.synced, isTrue);
    expect(parsed.lines.map(ms), [1000, 62500, 63250, 123456, 184500]);
    expect(parsed.lines.map((l) => l.text), ['a', 'b', 'c', 'd', 'e']);
  });

  test('several stamps share one line and lines are sorted', () {
    final parsed = parseLrc('[00:30.00][00:10.00]chorus\n[00:20.00]verse\n');
    expect(
      [for (final l in parsed.lines) (ms(l), l.text)],
      [(10000, 'chorus'), (20000, 'verse'), (30000, 'chorus')],
    );
  });

  test('header tags are ignored and offset shifts lines sooner', () {
    final parsed = parseLrc(
      '[ar:Djo]\n[ti:End Of Beginning]\n[offset:+500]\n[00:10.00]hello\n',
    );
    expect(parsed.lines, hasLength(1));
    expect(ms(parsed.lines[0]), 9500);
    final later = parseLrc('[offset:-250]\n[00:10.00]hello');
    expect(ms(later.lines[0]), 10250);
    // Never before the start of the song.
    final clamped = parseLrc('[offset:5000]\n[00:01.00]hello');
    expect(ms(clamped.lines[0]), 0);
  });

  test('word tags are removed', () {
    final parsed = parseLrc(
      '[00:05.00]<00:05.00>Hel<00:05.40>lo <00:06.00>world\n',
    );
    expect(parsed.lines[0].text, 'Hello world');
    final angle = parseLrc('[00:05.00]1 < 2 and 3 > 2');
    expect(angle.lines[0].text, '1 < 2 and 3 > 2');
  });

  test('empty stamped lines are kept as gaps', () {
    final parsed = parseLrc('[00:01.00]one\n[00:05.00]\n[00:09.00]two');
    expect(parsed.lines, hasLength(3));
    expect(parsed.lines[1].text, '');
  });

  test('equal stamps keep the order they were written in', () {
    final parsed = parseLrc('[00:01.00]first\n[00:01.00]second\n[00:01.00]third');
    expect(parsed.lines.map((l) => l.text), ['first', 'second', 'third']);
  });

  test('unstamped lines in a synced file are dropped', () {
    final parsed = parseLrc('Lyrics by someone\n[00:01.00]one\n');
    expect(parsed.lines, hasLength(1));
    expect(parsed.synced, isTrue);
  });

  test('plain text is not synced', () {
    final parsed = parseLrc('\n\nfirst\nsecond\n\n\n\nthird\n\n');
    expect(parsed.synced, isFalse);
    expect(parsed.lines.map((l) => l.text), ['first', 'second', '', 'third']);
    expect(parsed.lines.every((l) => l.time == null), isTrue);
  });

  test('section markers and odd tags are text, not stamps', () {
    final parsed = parseLrc('[00:01.00][Chorus] hey\n[Verse 1]\nplain');
    expect(parsed.synced, isTrue);
    expect(parsed.lines, hasLength(1));
    expect(parsed.lines[0].text, '[Chorus] hey');
    expect(parseLrc('[Verse 1]\nplain').synced, isFalse);
    expect(parseLrc('[1:2:3:4]x').synced, isFalse);
    expect(parseLrc('intro\n [00:01.5] x').synced, isTrue);
  });

  test('a header-looking line stays a lyric in plain text', () {
    final parsed = parseLrc('[Verse: Djo]\nhello');
    expect(parsed.synced, isFalse);
    expect(parsed.lines.map((l) => l.text), ['[Verse: Djo]', 'hello']);
  });

  test('malformed stamps do not throw or parse', () {
    const bad = [
      '[',
      '[]',
      '[::]',
      '[00:]x',
      '[:00]x',
      '[aa:bb]x',
      '[00:00.]x',
      '[00:00.1234]x',
      '[0000:00]x',
      '[00:001]x',
      '[00:00',
      '[9999999999999999999999:00]x',
      '﻿',
    ];
    for (final text in bad) {
      expect(parseLrc(text).synced, isFalse, reason: text);
    }
  });

  test('a byte order mark and CRLF are tolerated', () {
    final parsed = parseLrc('﻿[00:01.00]one\r\n[00:02.00]two\r\n');
    expect(parsed.lines, hasLength(2));
    expect(parsed.lines[1].text, 'two');
  });
}
