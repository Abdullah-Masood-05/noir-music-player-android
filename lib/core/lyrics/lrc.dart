// A hand-rolled LRC reader. LRC is loosely specified and written by many
// tools, so this accepts what real files contain and ignores the rest instead
// of rejecting a file for one odd line.
//
// A port of the desktop app's `src/lyrics/lrc.rs`.

import 'dart:convert';

import 'lyrics_model.dart';

/// The lines of an LRC document and whether any carried a timestamp. A
/// document with no timestamps at all comes back as plain text lines.
class ParsedLrc {
  const ParsedLrc(this.lines, {required this.synced});

  final List<LyricLine> lines;
  final bool synced;
}

/// Reads `[mm:ss]`, `[mm:ss.xx]`, `[mm:ss.xxx]` and `[mm:ss:xx]` stamps (any
/// number in front of one line), applies `[offset:]`, ignores the other
/// `[key:value]` header tags, drops enhanced-LRC `<mm:ss.xx>` word tags and
/// sorts the lines by time.
ParsedLrc parseLrc(String input) {
  final text = input.startsWith('﻿') ? input.substring(1) : input;
  var offsetMs = 0;
  final stamped = <({int ms, String text})>[];

  for (final raw in const LineSplitter().convert(text)) {
    var rest = raw.trim();
    final stamps = <int>[];
    while (rest.startsWith('[')) {
      final after = rest.substring(1);
      final end = after.indexOf(']');
      if (end < 0) break;
      final tag = after.substring(0, end);
      final ms = _parseTimestamp(tag);
      if (ms != null) {
        stamps.add(ms);
      } else {
        final header = _headerTag(tag);
        if (header == null) break;
        if (header.key.toLowerCase() == 'offset') {
          offsetMs = _parseOffset(header.value);
        }
      }
      rest = after.substring(end + 1).trimLeft();
    }
    if (stamps.isEmpty) continue;
    final words = _stripWordTags(rest);
    for (final ms in stamps) {
      stamped.add((ms: ms, text: words));
    }
  }

  if (stamped.isEmpty) {
    // Without a single stamp this is plain text; keep every line as written,
    // since `[Verse: Djo]` is a lyric there, not a header.
    return ParsedLrc(plainLines(const LineSplitter().convert(text)), synced: false);
  }
  // A stable sort by time: equal stamps keep the order they were written in.
  final order = List<int>.generate(stamped.length, (i) => i)
    ..sort((a, b) {
      final byTime = stamped[a].ms.compareTo(stamped[b].ms);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  // A positive offset makes lyrics appear sooner, per the LRC convention.
  final lines = [
    for (final i in order)
      LyricLine(
        time: Duration(
          milliseconds: stamped[i].ms - offsetMs < 0
              ? 0
              : stamped[i].ms - offsetMs,
        ),
        text: stamped[i].text,
      ),
  ];
  return ParsedLrc(lines, synced: true);
}

/// Plain text as lines: trailing spaces removed, runs of blank lines folded
/// into one and blank lines at either end dropped.
List<LyricLine> plainLines(Iterable<String> lines) {
  final out = <LyricLine>[];
  for (final line in lines) {
    final text = line.trimRight();
    if (text.isEmpty && (out.isEmpty || out.last.text.isEmpty)) continue;
    out.add(LyricLine(text: text));
  }
  while (out.isNotEmpty && out.last.text.isEmpty) {
    out.removeLast();
  }
  return out;
}

/// `[offset:+500]`: a signed whole number of milliseconds, else 0.
int _parseOffset(String value) {
  var text = value.trim();
  while (text.startsWith('+')) {
    text = text.substring(1);
  }
  return int.tryParse(text) ?? 0;
}

/// `[ar:Artist]`: letters, a colon, anything. Never a time stamp.
({String key, String value})? _headerTag(String tag) {
  final colon = tag.indexOf(':');
  if (colon < 0) return null;
  final key = tag.substring(0, colon);
  if (key.length < 2 || !key.codeUnits.every(_isAsciiLetter)) return null;
  return (key: key, value: tag.substring(colon + 1));
}

bool _isAsciiLetter(int unit) =>
    (unit >= 0x41 && unit <= 0x5a) || (unit >= 0x61 && unit <= 0x7a);

bool _digits(String text, int max) =>
    text.isNotEmpty &&
    text.length <= max &&
    text.codeUnits.every((u) => u >= 0x30 && u <= 0x39);

/// `mm:ss`, `mm:ss.xx`, `mm:ss.xxx` or `mm:ss:xx` in milliseconds.
int? _parseTimestamp(String tag) {
  final colon = tag.indexOf(':');
  if (colon < 0) return null;
  final minutes = tag.substring(0, colon);
  final rest = tag.substring(colon + 1);
  final split = rest.indexOf(RegExp(r'[.:]'));
  final seconds = split < 0 ? rest : rest.substring(0, split);
  final fraction = split < 0 ? null : rest.substring(split + 1);
  if (!_digits(minutes, 3) || !_digits(seconds, 2)) return null;
  var fractionMs = 0;
  if (fraction != null) {
    if (!_digits(fraction, 3)) return null;
    final value = int.parse(fraction);
    fractionMs = switch (fraction.length) {
      1 => value * 100,
      2 => value * 10,
      _ => value,
    };
  }
  return (int.parse(minutes) * 60 + int.parse(seconds)) * 1000 + fractionMs;
}

/// Removes enhanced-LRC word stamps such as `<00:12.34>`; other angle brackets
/// are lyrics and stay.
String _stripWordTags(String text) {
  if (!text.contains('<')) return text;
  final out = StringBuffer();
  var rest = text;
  while (true) {
    final start = rest.indexOf('<');
    if (start < 0) break;
    out.write(rest.substring(0, start));
    final after = rest.substring(start + 1);
    final end = after.indexOf('>');
    if (end >= 0 && _parseTimestamp(after.substring(0, end)) != null) {
      rest = after.substring(end + 1);
    } else {
      out.write('<');
      rest = after;
    }
  }
  out.write(rest);
  // A stamp between two words leaves a double space; one inside a word joins it.
  return out
      .toString()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .join(' ');
}
