// Turns the title and artist of a library file into something a lyrics
// service can match. Files named by a downloader or tagged by hand carry
// numbering, "(Official Video)" and "Artist - Title" in the title field; the
// services want the bare song and its artist. Everything here is pure.
//
// A port of the desktop app's `src/lyrics/clean.rs`.

/// A song as the lyrics services should see it.
class Cleaned {
  const Cleaned({this.artist, required this.title});

  /// Null when the file gives no usable artist.
  final String? artist;
  final String title;

  @override
  bool operator ==(Object other) =>
      other is Cleaned && other.artist == artist && other.title == title;

  @override
  int get hashCode => Object.hash(artist, title);

  @override
  String toString() => 'Cleaned($artist, $title)';

  /// Progressively looser forms, this one first, with repeats removed:
  /// without `feat.`, without a trailing "(...)", with only the first artist
  /// of a list.
  List<Cleaned> variants() {
    final out = <Cleaned>[this];
    void push(Cleaned next) {
      if (!out.any((seen) => _same(seen, next))) out.add(next);
    }

    final noFeat = Cleaned(
      artist: artist == null ? null : stripFeat(artist!),
      title: stripFeat(title),
    );
    push(noFeat);
    final noParen = Cleaned(
      artist: noFeat.artist,
      title: stripTrailingGroup(noFeat.title),
    );
    push(noParen);
    push(
      Cleaned(
        artist: noParen.artist == null ? null : firstArtist(noParen.artist!),
        title: noParen.title,
      ),
    );
    return out;
  }

  /// The loosest variant: what a fuzzy search should be asked for.
  Cleaned loose() => variants().last;
}

const List<String> _audioExtensions = [
  'mp3',
  'flac',
  'm4a',
  'wav',
  'ogg',
  'opus',
  'aac',
  'wma',
  'aiff',
  'alac',
];

/// Words that only ever describe the upload, never the song. A bracket or a
/// trailing " - " part made of nothing else is removed.
const Set<String> _junkWords = {
  'official',
  'music',
  'video',
  'lyrics',
  'lyric',
  'lyrical',
  'audio',
  'visualizer',
  'visualiser',
  'hd',
  '4k',
  'hq',
  'mv',
  'explicit',
  'clean',
  'remastered',
  'remaster',
  'full',
  'song',
  'with',
  'letra',
  'oficial',
};

const Set<String> _placeholderArtists = {
  'unknown',
  'unknown artist',
  'va',
  'various artists',
  'n a',
};

final RegExp _alphanumeric = RegExp(r'[\p{L}\p{N}\p{M}]', unicode: true);
final RegExp _whitespaceRun = RegExp(r'\s+');

bool _isDigitUnit(int unit) => unit >= 0x30 && unit <= 0x39;

bool _allDigits(String text) =>
    text.isNotEmpty && text.codeUnits.every(_isDigitUnit);

/// Lowercase letters and digits separated by single spaces, so that
/// "Don't Stop" and "dont stop" compare equal.
String normalize(String text) {
  final out = StringBuffer();
  var last = ''; // last character written, to avoid doubled spaces
  var empty = true;
  for (final rune in text.runes) {
    if (rune == 0x27 || rune == 0x2019) continue;
    final char = String.fromCharCode(rune);
    if (_alphanumeric.hasMatch(char)) {
      final lower = char.toLowerCase();
      out.write(lower);
      last = lower;
      empty = false;
    } else if (!empty && last != ' ') {
      out.write(' ');
      last = ' ';
    }
  }
  return out.toString().trimRight();
}

/// Tags that say nothing: "Unknown Artist", "<unknown>", "Various Artists".
bool isPlaceholderArtist(String artist) {
  final normalized = normalize(artist);
  return normalized.isEmpty || _placeholderArtists.contains(normalized);
}

/// Whether two names plausibly name the same thing: equal once normalised, or
/// one contains the other ("Imagine Dragons, JID" and "Imagine Dragons").
bool similar(String a, String b) {
  final na = normalize(a);
  final nb = normalize(b);
  if (na.isEmpty || nb.isEmpty) return false;
  // Whole words only, so that the artist "A" does not match every title.
  final paddedA = ' $na ';
  final paddedB = ' $nb ';
  return paddedA.contains(paddedB) || paddedB.contains(paddedA);
}

/// How well a service's [title] and [artist] match the song, or null when they
/// do not. An exact title scores above a similar one, and a matching artist
/// adds to either. A title that is only similar is accepted solely together
/// with a similar artist, so "End Of Beginning Remix" by someone else is not
/// "End Of Beginning" by Djo.
int? matchScore(String title, String artist, List<Cleaned> wanted) {
  final titleKey = normalize(title);
  final exactTitle = wanted.any((w) => normalize(w.title) == titleKey);
  if (!exactTitle && !wanted.any((w) => similar(w.title, title))) return null;
  final artists = [
    for (final w in wanted)
      if (w.artist != null) w.artist!,
  ];
  final artistKey = normalize(artist);
  final exactArtist = artists.any((a) => normalize(a) == artistKey);
  final similarArtist = exactArtist || artists.any((a) => similar(a, artist));
  if (!exactTitle && artists.isNotEmpty && !similarArtist) return null;
  final titlePoints = exactTitle ? 40 : 10;
  final artistPoints = exactArtist ? 30 : (similarArtist ? 15 : 0);
  return titlePoints + artistPoints;
}

/// The song to look up, from the title and artist tags of a file.
Cleaned clean(String title, String artist) => candidates(title, artist).first;

/// Readings of the tags, best first. There is a second one only when there is
/// no artist and the title reads "A - B", which could be either order.
List<Cleaned> candidates(String title, String artist) {
  final collapsedArtist = _collapse(artist);
  final tagged = isPlaceholderArtist(collapsedArtist) ? null : collapsedArtist;
  final text = _cleanText(title);
  final parts = _splitParts(text);

  // A title that was nothing but upload junk falls back to what was there.
  final joined = parts.join(' - ');
  final whole = joined.isEmpty ? _collapse(title) : joined;
  if (parts.length < 2) {
    return [Cleaned(artist: tagged, title: whole)];
  }
  final left = parts[0];
  final right = parts.sublist(1).join(' - ');
  if (tagged != null) {
    final String resultArtist;
    final String resultTitle;
    if (similar(tagged, left)) {
      resultArtist = left;
      resultTitle = right;
    } else if (similar(tagged, right)) {
      resultArtist = right;
      resultTitle = left;
    } else {
      // The dash is part of the title ("Song - Live at Wembley").
      resultArtist = tagged;
      resultTitle = whole;
    }
    return [Cleaned(artist: resultArtist, title: resultTitle)];
  }
  return [
    Cleaned(artist: left, title: right),
    Cleaned(artist: right, title: left),
  ];
}

bool _same(Cleaned a, Cleaned b) {
  final artistA = a.artist == null ? null : normalize(a.artist!);
  final artistB = b.artist == null ? null : normalize(b.artist!);
  return normalize(a.title) == normalize(b.title) && artistA == artistB;
}

/// "artist - title" as typed into a search box, split at the first dash.
({String artist, String title})? splitQuery(String query) {
  final normalized = query
      .replaceAll(' ', ' ')
      .replaceAll(' – ', ' - ')
      .replaceAll(' — ', ' - ');
  final at = normalized.indexOf(' - ');
  if (at < 0) return null;
  final artist = _collapse(normalized.substring(0, at));
  final title = _collapse(normalized.substring(at + 3));
  if (artist.isEmpty || title.isEmpty) return null;
  return (artist: artist, title: title);
}

String _collapse(String text) => text
    .split(_whitespaceRun)
    .where((word) => word.isNotEmpty)
    .join(' ');

/// Everything that does not need the artist: extension, underscores, track
/// number, `| ...` tails and bracketed upload junk.
String _cleanText(String raw) {
  var text = raw.trim();
  final dot = text.lastIndexOf('.');
  if (dot >= 0) {
    final extension = text.substring(dot + 1).toLowerCase();
    if (_audioExtensions.contains(extension)) text = text.substring(0, dot);
  }
  text = _collapse(text.replaceAll('_', ' '));
  text = _stripTrackNumber(text);
  final pipe = text.indexOf('|');
  if (pipe >= 0) text = text.substring(0, pipe);
  return _collapse(_removeJunkGroups(text));
}

/// "03 - ", "03. ", "03) " and "3 - ", but not "99 Problems" or "1-800".
String _stripTrackNumber(String text) {
  var digits = 0;
  while (digits < text.length && _isDigitUnit(text.codeUnitAt(digits))) {
    digits++;
  }
  if (digits == 0 || digits > 3) return text;
  final after = text.substring(digits);
  final trimmed = after.trimLeft();
  final hadSpace = trimmed.length != after.length;
  if (trimmed.isEmpty) return text;
  final first = trimmed[0];
  final String rest;
  if ((first == '-' || first == '–' || first == '—') &&
      (hadSpace || trimmed.substring(1).startsWith(' '))) {
    rest = trimmed.substring(1);
  } else if ((first == '.' || first == ')') &&
      trimmed.substring(1).startsWith(' ')) {
    rest = trimmed.substring(1);
  } else {
    return text;
  }
  final stripped = rest.trimLeft();
  return stripped.isEmpty ? text : stripped;
}

const List<String> _openers = ['(', '[', '{', '【', '（'];

String _closer(String open) => switch (open) {
  '(' => ')',
  '[' => ']',
  '{' => '}',
  '【' => '】',
  _ => '）',
};

/// Index of the first opening bracket in [text] at or after [from], or -1.
int _findOpener(String text, int from) {
  var best = -1;
  for (final opener in _openers) {
    final at = text.indexOf(opener, from);
    if (at >= 0 && (best < 0 || at < best)) best = at;
  }
  return best;
}

/// Drops "(Official Video)", "[Lyrics]", "(Remastered 2011)" and the like,
/// and keeps every other bracket ("(Jawani Phir Nahi Ani 2)").
String _removeJunkGroups(String text) {
  final out = StringBuffer();
  var rest = text;
  while (true) {
    final start = _findOpener(rest, 0);
    if (start < 0) break;
    final open = rest[start];
    final close = _closer(open);
    final innerStart = start + open.length;
    final closeAt = rest.indexOf(close, innerStart);
    if (closeAt < 0) break;
    final inner = rest.substring(innerStart, closeAt);
    final end = closeAt + close.length;
    out.write(rest.substring(0, start));
    if (_isJunk(inner)) {
      out.write(' ');
    } else {
      out.write(rest.substring(start, end));
    }
    rest = rest.substring(end);
  }
  out.write(rest);
  return out.toString();
}

/// Only upload words, plus a year when it follows "remastered".
bool _isJunk(String text) {
  final words = normalize(text).split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return false;
  final remaster = words.any((w) => w.startsWith('remaster'));
  return words.every(
    (word) =>
        _junkWords.contains(word) ||
        (remaster && word.length == 4 && _allDigits(word)) ||
        word == '720p' ||
        word == '1080p' ||
        word == '1440p' ||
        word == '2160p',
  );
}

/// "A - B - C" as parts, with trailing upload parts ("- Official Video")
/// removed. The dashes counted are " - ", with spaces, and the en and em dash.
List<String> _splitParts(String text) {
  final replaced = text
      .replaceAll(' – ', ' - ')
      .replaceAll(' — ', ' - ');
  final parts = replaced
      .split(' - ')
      .map(_collapse)
      .where((part) => part.isNotEmpty)
      .toList();
  while (parts.length > 1 && _isJunk(parts.last)) {
    parts.removeLast();
  }
  return parts;
}

/// ASCII-only lowercase: unlike `toLowerCase`, it never changes the length.
String _asciiLower(String text) {
  final units = text.codeUnits.map((u) => u >= 0x41 && u <= 0x5a ? u + 32 : u);
  return String.fromCharCodes(units);
}

/// Removes `feat. X`, `(ft. X)` and `[featuring X]`: the bracket alone when
/// bracketed, everything after it otherwise.
String stripFeat(String input) {
  const open = ['(feat', '[feat', '(ft.', '[ft.', '(ft ', '[ft '];
  const plain = [' feat.', ' feat ', ' ft.', ' ft ', ' featuring '];
  var text = input;
  var lower = _asciiLower(input);
  while (true) {
    var start = -1;
    for (final marker in open) {
      final at = lower.indexOf(marker);
      if (at >= 0 && (start < 0 || at < start)) start = at;
    }
    if (start < 0) break;
    final close = _closer(text[start]);
    final closeAt = text.indexOf(close, start);
    final end = closeAt < 0 ? text.length : closeAt + close.length;
    text = '${text.substring(0, start)} ${text.substring(end)}';
    lower = '${lower.substring(0, start)} ${lower.substring(end)}';
  }
  var cut = -1;
  for (final marker in plain) {
    final at = lower.indexOf(marker);
    if (at >= 0 && (cut < 0 || at < cut)) cut = at;
  }
  if (cut >= 0) text = text.substring(0, cut);
  return _collapse(text);
}

/// "Behka Re (Jawani Phir Nahi Ani 2)" to "Behka Re".
String stripTrailingGroup(String text) {
  final trimmed = text.trimRight();
  if (trimmed.isEmpty) return text;
  final String open;
  switch (trimmed[trimmed.length - 1]) {
    case ')':
      open = '(';
    case ']':
      open = '[';
    default:
      return text;
  }
  final start = trimmed.lastIndexOf(open);
  if (start >= 0 && trimmed.substring(0, start).trim().isNotEmpty) {
    return trimmed.substring(0, start).trim();
  }
  return text;
}

/// "Imagine Dragons, JID" and "A & B" and "A x B" to the first name.
String firstArtist(String text) {
  final lower = _asciiLower(text);
  var cut = -1;
  for (final marker in const [',', '&', ' x ']) {
    final at = lower.indexOf(marker);
    if (at >= 0 && (cut < 0 || at < cut)) cut = at;
  }
  if (cut >= 0 && text.substring(0, cut).trim().isNotEmpty) {
    return text.substring(0, cut).trim();
  }
  return text.trim();
}
