// What a lyrics lookup works with and produces. Pure Dart: no Flutter, no
// platform plugins, so all of it is unit-tested.
//
// A port of the desktop app's `src/lyrics/mod.rs`.

import 'clean.dart' as clean;

/// One line of lyrics. Plain lyrics have no times.
class LyricLine {
  const LyricLine({this.time, required this.text});

  final Duration? time;
  final String text;

  Map<String, Object?> toJson() => {'time': time?.inMilliseconds, 'text': text};

  /// Null when [json] is not a line.
  static LyricLine? fromJson(Object? json) {
    if (json is! Map) return null;
    final text = json['text'];
    final time = json['time'];
    if (text is! String) return null;
    if (time != null && time is! int) return null;
    return LyricLine(
      time: time == null ? null : Duration(milliseconds: time as int),
      text: text,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LyricLine && other.time == time && other.text == text;

  @override
  int get hashCode => Object.hash(time, text);

  @override
  String toString() => 'LyricLine($time, $text)';
}

/// Where lyrics came from, shown under them.
enum LyricsSource { localLrc, localTxt, embedded, lrclib, youtubeMusic }

/// How many requests one song may cost online: LRCLIB's exact lookup and its
/// search, then YouTube Music's search, watch-next page and lyrics page.
const int maxLyricsRequests = 5;

/// The most the timing may be shifted either way, in milliseconds.
const int maxLyricsOffsetMs = 30000;

class Lyrics {
  const Lyrics({
    required this.lines,
    required this.synced,
    required this.source,
    this.credit,
  });

  final List<LyricLine> lines;

  /// Every line has a time.
  final bool synced;
  final LyricsSource source;

  /// Who the lyrics are licensed from, when the source says.
  final String? credit;

  /// The footer under the lyrics: "LRCLIB", "YouTube Music · Musixmatch".
  String get attribution => switch (source) {
    LyricsSource.localLrc => 'Local .lrc',
    LyricsSource.localTxt => 'Local .txt',
    LyricsSource.embedded => 'Embedded',
    LyricsSource.lrclib => 'LRCLIB',
    LyricsSource.youtubeMusic =>
      credit == null ? 'YouTube Music' : 'YouTube Music · $credit',
  };

  /// The line to highlight at [position], with the song's timing [offsetMs]
  /// (milliseconds, positive for lyrics that should appear sooner) applied.
  int? currentLine(Duration position, int offsetMs) {
    if (!synced) return null;
    return currentIndex(lines, position + Duration(milliseconds: offsetMs));
  }

  /// Where to seek to make line [index] the current one under [offsetMs]: its
  /// time minus the offset, never before the start of the song.
  Duration? startPosition(int index, int offsetMs) {
    if (index < 0 || index >= lines.length) return null;
    final time = lines[index].time;
    if (time == null) return null;
    final shifted = time - Duration(milliseconds: offsetMs);
    return shifted.isNegative ? Duration.zero : shifted;
  }

  Map<String, Object?> toJson() => {
    'lines': [for (final line in lines) line.toJson()],
    'synced': synced,
    'source': source.name,
    'credit': credit,
  };

  /// Null when [json] is not lyrics.
  static Lyrics? fromJson(Object? json) {
    if (json is! Map) return null;
    final rawLines = json['lines'];
    final synced = json['synced'];
    final source = LyricsSource.values
        .where((s) => s.name == json['source'])
        .firstOrNull;
    final credit = json['credit'];
    if (rawLines is! List || synced is! bool || source == null) return null;
    if (credit != null && credit is! String) return null;
    final lines = <LyricLine>[];
    for (final raw in rawLines) {
      final line = LyricLine.fromJson(raw);
      if (line == null) return null;
      lines.add(line);
    }
    return Lyrics(
      lines: lines,
      synced: synced,
      source: source,
      credit: credit as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! Lyrics ||
        other.synced != synced ||
        other.source != source ||
        other.credit != credit ||
        other.lines.length != lines.length) {
      return false;
    }
    for (var i = 0; i < lines.length; i++) {
      if (other.lines[i] != lines[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(synced, source, credit, lines.length);
}

/// The index of the last line at or before [position], or null before the
/// first line. [lines] must be sorted by time.
int? currentIndex(List<LyricLine> lines, Duration position) {
  var low = 0;
  var high = lines.length;
  while (low < high) {
    final mid = low + ((high - low) >> 1);
    final time = lines[mid].time;
    if (time != null && time <= position) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return low == 0 ? null : low - 1;
}

/// What a lookup found.
sealed class LyricsOutcome {
  const LyricsOutcome();
}

class LyricsFound extends LyricsOutcome {
  const LyricsFound(this.lyrics);

  final Lyrics lyrics;

  @override
  bool operator ==(Object other) =>
      other is LyricsFound && other.lyrics == lyrics;

  @override
  int get hashCode => lyrics.hashCode;
}

class LyricsInstrumental extends LyricsOutcome {
  const LyricsInstrumental();
}

/// Every source answered and none has the song.
class LyricsNotFound extends LyricsOutcome {
  const LyricsNotFound();
}

/// A source could not be asked or did not answer; worth trying again.
class LyricsUnavailable extends LyricsOutcome {
  const LyricsUnavailable();
}

/// A song to find lyrics for.
class LyricsQuery {
  const LyricsQuery({
    this.path,
    required this.title,
    required this.artist,
    this.album = '',
    required this.duration,
    this.videoId,
  });

  /// The audio file, when the song is a local one.
  final String? path;
  final String title;
  final String artist;
  final String album;
  final Duration duration;

  /// The YouTube video of the song, when known (a Discover track).
  final String? videoId;

  /// What the cache files this song under: the cleaned, normalised artist and
  /// title and the length in whole seconds. The same song in two folders and a
  /// renamed file share one entry, which a path would split apart.
  String get key {
    final cleaned = clean.clean(title, artist);
    final seconds = (duration.inMicroseconds / Duration.microsecondsPerSecond)
        .round();
    return '${clean.normalize(cleaned.artist ?? '')}|'
        '${clean.normalize(cleaned.title)}|$seconds';
  }

  /// "Artist - Title" for the search box, from the cleaned tags.
  String get suggestedSearch {
    final cleaned = clean.clean(title, artist);
    final name = cleaned.artist;
    return name == null ? cleaned.title : '$name - ${cleaned.title}';
  }
}

/// One entry of the "search again" list.
class LyricsCandidate {
  const LyricsCandidate({
    required this.artist,
    required this.title,
    required this.duration,
    required this.synced,
    required this.outcome,
  });

  final String artist;
  final String title;
  final Duration? duration;
  final bool synced;

  /// What picking it shows.
  final LyricsOutcome outcome;

  /// "Synced", "Plain" or "Instrumental".
  String get badge {
    if (outcome is LyricsInstrumental) return 'Instrumental';
    return synced ? 'Synced' : 'Plain';
  }
}

/// How many online requests one song may still cost.
class RequestBudget {
  RequestBudget([this._left = maxLyricsRequests]);

  int _left;

  /// Spends one request, if any is left.
  bool take() {
    if (_left <= 0) return false;
    _left--;
    return true;
  }
}

/// Set to stop a lookup early (the song changed).
class LyricsCancel {
  bool cancelled = false;
}

/// What one request to a service amounted to.
sealed class Fetch<T> {
  const Fetch();
}

/// The service answered with something.
class FetchHit<T> extends Fetch<T> {
  const FetchHit(this.value);

  final T value;
}

/// The service answered cleanly that it has nothing.
class FetchMiss<T> extends Fetch<T> {
  const FetchMiss();
}

/// No answer worth trusting: no connection, a timeout, a rate limit, a server
/// error or a reply that did not parse. Never cached.
class FetchFailed<T> extends Fetch<T> {
  const FetchFailed();
}
