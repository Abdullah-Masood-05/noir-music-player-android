// YouTube Music timed lyrics: the watch-next and lyrics-page parsing from
// trimmed fixtures, song picking and request bodies. Ported from the desktop
// app's `youtube.rs` tests. No network.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/lyrics/clean.dart';
import 'package:noir_player/core/lyrics/lyrics_model.dart';
import 'package:noir_player/core/lyrics/youtube_lyrics.dart';
import 'package:noir_player/core/services/youtube_search.dart';

// Trimmed from the shape of a live "next" answer: the tabs are Up next, Lyrics
// and Related; only Lyrics has an MPLYt browse id.
const next = '''{"contents":{"singleColumnMusicWatchNextResultsRenderer":{"tabbedRenderer":{"watchNextTabbedResultsRenderer":{"tabs":[
  {"tabRenderer":{"title":"Up next","content":{"musicQueueRenderer":{}}}},
  {"tabRenderer":{"title":"Lyrics","endpoint":{"browseEndpoint":{"browseId":"MPLYt_abc123-XYZ","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_TRACK_LYRICS"}}}}}},
  {"tabRenderer":{"title":"Related","endpoint":{"browseEndpoint":{"browseId":"MPTRt_other"}}}}]}}}}}''';

// Trimmed from a live lyrics page. Lines are deliberately out of order, and
// the third has its time as a number.
const page = '''{"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":{"timedLyricsModel":{"lyricsData":{
  "timedLyricsData":[
    {"lyricLine":"Of beginning ","cueRange":{"startTimeMilliseconds":"15000","endTimeMilliseconds":"18000","metadata":{"id":"2"}}},
    {"lyricLine":"I'll be in the end","cueRange":{"startTimeMilliseconds":"12500","endTimeMilliseconds":"15000","metadata":{"id":"1"}}},
    {"lyricLine":"","cueRange":{"startTimeMilliseconds":20000}},
    {"lyricLine":"no time","cueRange":{}},
    {"cueRange":{"startTimeMilliseconds":"21000"}}
  ],
  "sourceMessage":"Source: Musixmatch"}}}}}}}}}''';

Map<String, Object?> pageWith(Object? message) => {
  'contents': {
    'elementRenderer': {
      'newElement': {
        'type': {
          'componentType': {
            'model': {
              'timedLyricsModel': {
                'lyricsData': {
                  'timedLyricsData': [
                    {
                      'lyricLine': 'x',
                      'cueRange': {'startTimeMilliseconds': '1'},
                    },
                  ],
                  'sourceMessage': message,
                },
              },
            },
          },
        },
      },
    },
  },
};

YouTubeSongHit song(String id, String title, String artist, int? seconds) =>
    YouTubeSongHit(
      videoId: id,
      title: title,
      artist: artist,
      duration: seconds == null ? null : Duration(seconds: seconds),
    );

void main() {
  test('the lyrics tab is found by its browse id', () {
    expect(ytLyricsBrowseId(jsonDecode(next)), 'MPLYt_abc123-XYZ');
    final without = {
      'contents': {
        'singleColumnMusicWatchNextResultsRenderer': {
          'tabbedRenderer': {
            'watchNextTabbedResultsRenderer': {
              'tabs': [
                {
                  'tabRenderer': {'title': 'Lyrics', 'unselectable': true},
                },
                {
                  'tabRenderer': {
                    'endpoint': {
                      'browseEndpoint': {'browseId': 'MPTRt_other'},
                    },
                  },
                },
              ],
            },
          },
        },
      },
    };
    expect(ytLyricsBrowseId(without), isNull);
  });

  test('timed lines are sorted and credited', () {
    final timed = ytTimedLyrics(jsonDecode(page))!;
    expect(timed.credit, 'Musixmatch');
    expect([for (final l in timed.lines) (l.time!.inMilliseconds, l.text)], [
      (12500, "I'll be in the end"),
      (15000, 'Of beginning'),
      (20000, ''),
    ]);
  });

  test('the credit is optional and may lack its prefix', () {
    expect(ytTimedLyrics(pageWith('LyricFind'))!.credit, 'LyricFind');
    expect(ytTimedLyrics(pageWith('Source:  '))!.credit, isNull);
    expect(ytTimedLyrics(pageWith(null))!.credit, isNull);
  });

  test('malformed pages have no lyrics and do not throw', () {
    const model =
        '{"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":{"timedLyricsModel":{"lyricsData":';
    const close = '}}}}}}}}';
    final bad = [
      'null',
      '[]',
      '{}',
      '{"contents":"x"}',
      '$model{}$close',
      '$model{"timedLyricsData":"x"}$close',
      '$model{"timedLyricsData":[1,null,{"lyricLine":5}]}$close',
      '$model{"timedLyricsData":[{"lyricLine":"  ","cueRange":{"startTimeMilliseconds":"1"}}]}$close',
    ];
    for (final text in bad) {
      final root = jsonDecode(text);
      expect(ytTimedLyrics(root), isNull, reason: text);
      expect(ytLyricsBrowseId(root), isNull, reason: text);
    }
  });

  test('equal start times keep their order', () {
    final root = jsonDecode('''{"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":{"timedLyricsModel":{"lyricsData":{"timedLyricsData":[
      {"lyricLine":"b","cueRange":{"startTimeMilliseconds":"5"}},
      {"lyricLine":"a","cueRange":{"startTimeMilliseconds":"5"}},
      {"lyricLine":"z","cueRange":{"startTimeMilliseconds":"1"}}]}}}}}}}}}''');
    expect(ytTimedLyrics(root)!.lines.map((l) => l.text), ['z', 'b', 'a']);
  });

  test('lines are capped', () {
    final lines = [
      for (var i = 0; i < ytMaxLines + 50; i++)
        {
          'lyricLine': 'line $i',
          'cueRange': {'startTimeMilliseconds': '$i'},
        },
    ];
    final root = {
      'contents': {
        'elementRenderer': {
          'newElement': {
            'type': {
              'componentType': {
                'model': {
                  'timedLyricsModel': {
                    'lyricsData': {'timedLyricsData': lines},
                  },
                },
              },
            },
          },
        },
      },
    };
    expect(ytTimedLyrics(root)!.lines, hasLength(ytMaxLines));
  });

  test('the first result of the right length and name is chosen', () {
    final wanted = [const Cleaned(artist: 'Djo', title: 'End Of Beginning')];
    const at = Duration(seconds: 159);
    final songs = [
      song('aaaaaaaaaaa', 'End Of Beginning (Live)', 'Djo', 250),
      song('bbbbbbbbbbb', 'Another Song', 'Djo', 159),
      song('ccccccccccc', 'End Of Beginning', 'Djo', null),
      song('ddddddddddd', 'End Of Beginning', 'Djo', 162),
      song('eeeeeeeeeee', 'End Of Beginning', 'Djo', 159),
    ];
    expect(pickYouTubeSong(songs, wanted, at)!.videoId, 'ddddddddddd');
    expect(pickYouTubeSong(songs.sublist(0, 3), wanted, at), isNull);
    final late = [song('fffffffffff', 'End Of Beginning', 'Djo', 163)];
    expect(pickYouTubeSong(late, wanted, at), isNull);
  });

  test('request bodies name the right clients', () {
    final web = jsonDecode(ytWebBody('vxa8ShIm9yw')) as Map;
    expect(web['context']['client']['clientName'], 'WEB_REMIX');
    expect(web['context']['client']['clientVersion'], '1.20241111.01.00');
    expect(web['videoId'], 'vxa8ShIm9yw');
    expect(web['isAudioOnly'], isTrue);
    final browse = jsonDecode(ytBrowseBody('MPLYt_x')) as Map;
    expect(browse['context']['client']['clientName'], 'ANDROID_MUSIC');
    expect(browse['context']['client']['clientVersion'], '7.21.50');
    expect(browse['browseId'], 'MPLYt_x');
  });

  test('video ids are checked', () {
    expect(isYouTubeVideoId('vxa8ShIm9yw'), isTrue);
    expect(isYouTubeVideoId('short'), isFalse);
    expect(isYouTubeVideoId('has space!!'), isFalse);
  });

  group('search results with lengths', () {
    Map<String, Object?> artistRun(String name) => {
      'text': name,
      'navigationEndpoint': {
        'browseEndpoint': {
          'browseEndpointContextSupportedConfigs': {
            'browseEndpointContextMusicConfig': {
              'pageType': 'MUSIC_PAGE_TYPE_ARTIST',
            },
          },
        },
      },
    };

    Map<String, Object?> item(
      String id,
      String title,
      String artist,
      String? clock,
    ) => {
      'musicResponsiveListItemRenderer': {
        'playlistItemData': {'videoId': id},
        'flexColumns': [
          {
            'musicResponsiveListItemFlexColumnRenderer': {
              'text': {
                'runs': [
                  {'text': title},
                ],
              },
            },
          },
          {
            'musicResponsiveListItemFlexColumnRenderer': {
              'text': {
                'runs': [
                  {'text': 'Song'},
                  {'text': ' • '},
                  artistRun(artist),
                  {'text': ' • '},
                  {'text': 'DECIDE'},
                  if (clock != null) ...[
                    {'text': ' • '},
                    {'text': clock},
                  ],
                ],
              },
            },
          },
        ],
      },
    };

    test('the length is the last run shaped like a clock', () {
      final hits = parseMusicSongHits({
        'contents': [
          item('aaaaaaaaaaa', 'End Of Beginning', 'Djo', '2:39'),
          item('bbbbbbbbbbb', 'Long One', 'Djo', '1:02:03'),
          item('ccccccccccc', 'No Length', 'Djo', null),
        ],
      });
      expect(hits.map((h) => h.videoId), [
        'aaaaaaaaaaa',
        'bbbbbbbbbbb',
        'ccccccccccc',
      ]);
      expect(hits[0].title, 'End Of Beginning');
      expect(hits[0].artist, 'Djo');
      expect(hits[0].duration, const Duration(minutes: 2, seconds: 39));
      expect(hits[1].duration, const Duration(hours: 1, minutes: 2, seconds: 3));
      expect(hits[2].duration, isNull);
    });

    test('odd input never throws', () {
      expect(parseMusicSongHits(null), isEmpty);
      expect(parseMusicSongHits('x'), isEmpty);
      expect(
        parseMusicSongHits({
          'a': [
            {'musicResponsiveListItemRenderer': 5},
            {'musicResponsiveListItemRenderer': {}},
          ],
        }),
        isEmpty,
      );
    });
  });
}
