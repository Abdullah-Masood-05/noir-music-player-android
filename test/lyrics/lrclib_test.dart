// LRCLIB parsing, scoring and URLs from fixture strings, ported from the
// desktop app's `lrclib.rs` tests. No network.

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/lyrics/clean.dart';
import 'package:noir_player/core/lyrics/lrclib.dart';
import 'package:noir_player/core/lyrics/lyrics_model.dart';

const get =
    r'''{"id":4021,"name":"End Of Beginning","trackName":"End Of Beginning","artistName":"Djo","albumName":"DECIDE","duration":159.0,"instrumental":false,"plainLyrics":"I'll be in the end\nOf beginning","syncedLyrics":"[00:12.50] I'll be in the end\n[00:15.00] Of beginning"}''';
const notFound =
    '{"code":404,"name":"TrackNotFound","message":"Failed to find specified track"}';

List<Cleaned> cleaned(String artist, String title) => [
  Cleaned(artist: artist, title: title),
];

LrclibRecord record(
  String title,
  String artist,
  double duration, {
  required bool synced,
}) => LrclibRecord(
  trackName: title,
  artistName: artist,
  duration: duration,
  instrumental: false,
  plainLyrics: 'plain words',
  syncedLyrics: synced ? '[00:01.00] words' : null,
);

LrclibRecord hit(Fetch<LrclibRecord> fetch) =>
    (fetch as FetchHit<LrclibRecord>).value;

void main() {
  test('a found record reads synced lyrics', () {
    final record = hit(parseLrclibGet(200, get));
    expect(record.title, 'End Of Beginning');
    expect(record.artist, 'Djo');
    expect(record.length, const Duration(seconds: 159));
    final found = record.found;
    expect(found, isA<LrclibSynced>());
    final lyrics = (found! as LrclibSynced).lyrics;
    expect(lyrics.synced, isTrue);
    expect(lyrics.source, LyricsSource.lrclib);
    expect(lyrics.lines, hasLength(2));
    expect(lyrics.lines[0].text, "I'll be in the end");
    expect(lyrics.lines[0].time, const Duration(milliseconds: 12500));
  });

  test('plain only, instrumental and empty records', () {
    const plainJson =
        '{"trackName":"A","artistName":"B","duration":100,"plainLyrics":"one\\n\\n\\ntwo","syncedLyrics":null}';
    final plain = hit(parseLrclibGet(200, plainJson)).found;
    expect(plain, isA<LrclibPlain>());
    final lyrics = (plain! as LrclibPlain).lyrics;
    expect(lyrics.synced, isFalse);
    expect(lyrics.lines, hasLength(3));

    const instrumentalJson =
        '{"trackName":"A","artistName":"B","duration":100,"instrumental":true,"plainLyrics":null,"syncedLyrics":null}';
    expect(
      hit(parseLrclibGet(200, instrumentalJson)).found,
      isA<LrclibInstrumental>(),
    );

    const emptyJson =
        '{"trackName":"A","artistName":"B","duration":100,"plainLyrics":"  ","syncedLyrics":""}';
    expect(hit(parseLrclibGet(200, emptyJson)).found, isNull);

    // Synced text that is not LRC falls back to the plain lyrics.
    const oddJson =
        '{"duration":1,"plainLyrics":"words","syncedLyrics":"no stamps here"}';
    expect(hit(parseLrclibGet(200, oddJson)).found, isA<LrclibPlain>());
  });

  test('statuses and bad bodies', () {
    expect(parseLrclibGet(404, notFound), isA<FetchMiss<LrclibRecord>>());
    expect(parseLrclibGet(429, '{}'), isA<FetchFailed<LrclibRecord>>());
    expect(parseLrclibGet(503, ''), isA<FetchFailed<LrclibRecord>>());
    expect(parseLrclibGet(500, 'oops'), isA<FetchFailed<LrclibRecord>>());
    for (final bad in ['', 'null', '[]', 'not json', '"x"', '{"duration":"x"}']) {
      expect(
        parseLrclibGet(200, bad),
        isA<FetchFailed<LrclibRecord>>(),
        reason: bad,
      );
    }
    expect(
      parseLrclibSearch(404, notFound),
      isA<FetchMiss<List<LrclibRecord>>>(),
    );
    expect(parseLrclibSearch(200, '[]'), isA<FetchMiss<List<LrclibRecord>>>());
    expect(
      parseLrclibSearch(429, '[]'),
      isA<FetchFailed<List<LrclibRecord>>>(),
    );
    expect(
      parseLrclibSearch(200, '{}'),
      isA<FetchFailed<List<LrclibRecord>>>(),
    );
    expect(
      parseLrclibSearch(200, 'nope'),
      isA<FetchFailed<List<LrclibRecord>>>(),
    );
    // One odd record does not spoil the rest.
    final mixed = parseLrclibSearch(
      200,
      '[1,null,{"duration":"x"},{"trackName":"A"}]',
    );
    expect((mixed as FetchHit<List<LrclibRecord>>).value, hasLength(1));
  });

  test('the duration must be within two seconds', () {
    final wanted = cleaned('Djo', 'End Of Beginning');
    const at = Duration(seconds: 159);
    final near = [record('End Of Beginning', 'Djo', 160.9, synced: true)];
    expect(chooseLrclibRecord(near, wanted, at), isNotNull);
    final far = [record('End Of Beginning', 'Djo', 162.5, synced: true)];
    expect(chooseLrclibRecord(far, wanted, at), isNull);
    const unknown = LrclibRecord(
      trackName: 'End Of Beginning',
      artistName: 'Djo',
      plainLyrics: 'words',
    );
    expect(chooseLrclibRecord([unknown], wanted, at), isNull);
  });

  test('synced beats plain and exact beats similar', () {
    final wanted = cleaned('Djo', 'End Of Beginning');
    const at = Duration(seconds: 159);
    var records = [
      record('End Of Beginning', 'Djo', 159, synced: false),
      record('End Of Beginning (Live)', 'Djo', 159, synced: true),
      record('End Of Beginning', 'Djo', 159, synced: true),
    ];
    final best = chooseLrclibRecord(records, wanted, at)!;
    expect(best.title, 'End Of Beginning');
    expect(best.found, isA<LrclibSynced>());
    // Synced is worth more than an exact title on a plain record.
    records = [
      record('End Of Beginning', 'Djo', 159, synced: false),
      record('End Of Beginning (Live)', 'Djo', 159, synced: true),
    ];
    expect(
      chooseLrclibRecord(records, wanted, at)!.title,
      'End Of Beginning (Live)',
    );
  });

  test('a different song is never chosen', () {
    final wanted = cleaned('Djo', 'End Of Beginning');
    const at = Duration(seconds: 159);
    expect(
      chooseLrclibRecord(
        [record('Another Song', 'Djo', 159, synced: true)],
        wanted,
        at,
      ),
      isNull,
    );
    // A similar title by another artist is not enough.
    expect(
      chooseLrclibRecord(
        [record('End Of Beginning Remix', 'Someone Else', 159, synced: true)],
        wanted,
        at,
      ),
      isNull,
    );
    // An exact title by a differently credited artist still is.
    expect(
      chooseLrclibRecord(
        [record('End Of Beginning', 'Joe Keery', 159, synced: true)],
        wanted,
        at,
      ),
      isNotNull,
    );
  });

  test('records without lyrics are skipped', () {
    final wanted = cleaned('Djo', 'End Of Beginning');
    const empty = LrclibRecord(
      trackName: 'End Of Beginning',
      artistName: 'Djo',
      duration: 159,
    );
    expect(
      chooseLrclibRecord([empty], wanted, const Duration(seconds: 159)),
      isNull,
    );
  });

  test('variants of the song match the record', () {
    final wanted = const Cleaned(
      artist: 'Imagine Dragons, JID',
      title: 'Enemy (feat. JID)',
    ).variants();
    final records = [record('Enemy', 'Imagine Dragons', 173, synced: true)];
    expect(
      chooseLrclibRecord(records, wanted, const Duration(seconds: 174)),
      isNotNull,
    );
  });

  test('urls are encoded and the placeholder album is left out', () {
    expect(
      lrclibGetUrl(
        'Imagine Dragons & JID',
        'Enemy (feat. JID)',
        'Arcane',
        174,
      ),
      'https://lrclib.net/api/get?artist_name=Imagine%20Dragons%20%26%20JID&track_name=Enemy%20%28feat.%20JID%29&album_name=Arcane&duration=174',
    );
    expect(
      lrclibGetUrl('Djo', 'End Of Beginning', null, 159),
      'https://lrclib.net/api/get?artist_name=Djo&track_name=End%20Of%20Beginning&duration=159',
    );
    expect(lrclibAlbumParam('Unknown Album'), isNull);
    expect(lrclibAlbumParam(' unknown album '), isNull);
    expect(lrclibAlbumParam('<unknown>'), isNull);
    expect(lrclibAlbumParam(''), isNull);
    expect(lrclibAlbumParam('DECIDE'), 'DECIDE');
    expect(
      lrclibSearchUrl([('q', 'Djo - End')]),
      'https://lrclib.net/api/search?q=Djo%20-%20End',
    );
    expect(lrclibEncode('café'), 'caf%C3%A9');
    expect(
      lrclibUserAgent('2.5.1'),
      'NoirPlayer/2.5.1 (https://github.com/Abdullah-Masood-05/noir-music-player-android)',
    );
  });

  test('search parameters follow what is known', () {
    final known = [
      const Cleaned(
        artist: 'Imagine Dragons, JID',
        title: 'Enemy (feat. JID)',
      ),
    ];
    expect(lrclibSearchParams(known), [
      ('track_name', 'Enemy'),
      ('artist_name', 'Imagine Dragons'),
    ]);
    expect(lrclibSearchParams([const Cleaned(title: 'Enemy')]), [
      ('track_name', 'Enemy'),
    ]);
    final ambiguous = candidates('Blinding Lights - The Weeknd', '');
    expect(lrclibSearchParams(ambiguous), [('q', 'Blinding Lights The Weeknd')]);
  });

  test('the manual list is capped and skips records without lyrics', () {
    final records = [
      for (var i = 0; i < 12; i++)
        record('Song $i', 'A', 100, synced: i % 2 == 0),
    ];
    records[0] = const LrclibRecord(
      trackName: 'Song 0',
      artistName: 'A',
      duration: 100,
    );
    final list = lrclibCandidates(records);
    expect(list, hasLength(maxLyricsCandidates));
    expect(list[0].title, 'Song 1');
    expect(list[0].synced, isFalse);
    expect(list[1].synced, isTrue);
  });

  test('copies that look alike are listed once', () {
    final records = [
      record('End of Beginning', 'Djo', 159, synced: true),
      record('End Of Beginning', 'djo', 159.4, synced: true),
      record('End of Beginning', 'Djo', 159, synced: false),
      record('End of Beginning', 'Djo', 163, synced: true),
    ];
    records.add(records[0]);
    final list = lrclibCandidates(records);
    expect([for (final c in list) (c.badge, c.duration!.inSeconds)], [
      ('Synced', 159),
      ('Plain', 159),
      ('Synced', 163),
    ]);
  });

  test('an instrumental record is a candidate with its own badge', () {
    const instrumental = LrclibRecord(
      trackName: 'A',
      artistName: 'B',
      duration: 100,
      instrumental: true,
    );
    final candidate = instrumental.candidate!;
    expect(candidate.badge, 'Instrumental');
    expect(candidate.outcome, isA<LyricsInstrumental>());
  });
}
