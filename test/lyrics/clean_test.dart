// Title and artist cleaning, ported from the desktop app's `clean.rs` tests.

import 'package:flutter_test/flutter_test.dart';
import 'package:noir_player/core/lyrics/clean.dart';

(String?, String) pair(String title, String artist) {
  final cleaned = clean(title, artist);
  return (cleaned.artist, cleaned.title);
}

(String?, String) some(String artist, String title) => (artist, title);

void main() {
  test('artist - title with a placeholder artist', () {
    expect(
      pair('Djo - End Of Beginning (Lyrics)', 'Unknown Artist'),
      some('Djo', 'End Of Beginning'),
    );
  });

  test('underscored download names are read', () {
    expect(
      pair('The_Weeknd_-_Blinding_Lights_(Official_Video)', ''),
      some('The Weeknd', 'Blinding Lights'),
    );
  });

  test('track numbers and extensions are removed', () {
    expect(
      pair(
        '03 - Shiraz Uppal - Behka Re (Jawani Phir Nahi Ani 2).mp3',
        '<unknown>',
      ),
      some('Shiraz Uppal', 'Behka Re (Jawani Phir Nahi Ani 2)'),
    );
    expect(pair('07. Hello.FLAC', ''), (null, 'Hello'));
    expect(pair('12) Hello', 'Adele'), some('Adele', 'Hello'));
    expect(pair('99 Problems', 'Jay-Z'), some('Jay-Z', '99 Problems'));
    expect(
      pair('1-800-273-8255', 'Logic'),
      some('Logic', '1-800-273-8255'),
    );
    expect(pair('7 Rings', 'Ariana Grande').$2, '7 Rings');
  });

  test('pipe tails and lists of artists', () {
    final c = clean('Imagine Dragons, JID - Enemy | Arcane | Lyrics', '');
    expect(c.artist, 'Imagine Dragons, JID');
    expect(c.title, 'Enemy');
    expect(c.loose().artist, 'Imagine Dragons');
  });

  test('the tag artist picks which side of the dash is the artist', () {
    expect(
      pair('End Of Beginning - Djo', 'Djo'),
      some('Djo', 'End Of Beginning'),
    );
    expect(
      pair('Djo - End Of Beginning', 'Djo'),
      some('Djo', 'End Of Beginning'),
    );
    expect(
      pair('Imagine Dragons - Enemy', 'Imagine Dragons, JID'),
      some('Imagine Dragons', 'Enemy'),
    );
    // The artist matches neither side: the dash belongs to the title.
    expect(
      pair('Layla - Acoustic Version', 'Derek'),
      some('Derek', 'Layla - Acoustic Version'),
    );
    // A trailing upload part is not a side.
    expect(pair('Hello - Official Video', 'Adele'), some('Adele', 'Hello'));
  });

  test('without an artist both orders are offered, artist first', () {
    final all = candidates('Blinding Lights - The Weeknd', 'Unknown Artist');
    expect(all, hasLength(2));
    expect(all[0].artist, 'Blinding Lights');
    expect(all[1].artist, 'The Weeknd');
    expect(all[1].title, 'Blinding Lights');
    expect(candidates('Blinding Lights', ''), hasLength(1));
  });

  test('en and em dashes split too', () {
    expect(
      pair('Djo – End Of Beginning', ''),
      some('Djo', 'End Of Beginning'),
    );
    expect(
      pair('Djo — End Of Beginning', ''),
      some('Djo', 'End Of Beginning'),
    );
    // A hyphen inside a word is not a separator.
    expect(pair('Jay-Z', 'Jay-Z').$2, 'Jay-Z');
  });

  test('upload junk is removed from every bracket style', () {
    const junkBrackets = [
      '(Official Video)',
      '[Official Music Video]',
      '(Lyrics)',
      '[LYRICS]',
      '(Lyric Video)',
      '(Lyrical)',
      '(Official Audio)',
      '(Visualizer)',
      '[HD]',
      '(4K)',
      '[HQ]',
      '(MV)',
      '(Explicit)',
      '(Clean)',
      '(Remastered)',
      '(Remastered 2011)',
      '[Remaster 2009]',
      '(Full Song)',
      '(With Lyrics)',
      '(Letra)',
      '(Video Oficial)',
      '(Official Lyric Video)',
      '(official audio hd)',
      '【Lyrics】',
    ];
    for (final junk in junkBrackets) {
      expect(pair('Hello $junk', 'Adele'), some('Adele', 'Hello'), reason: junk);
    }
  });

  test('brackets that belong to the title stay', () {
    const keeps = [
      '(Live)',
      '(feat. JID)',
      "(Taylor's Version)",
      '(Acoustic)',
      '[2011]',
      '(Remix)',
      '(Part 2)',
    ];
    for (final keep in keeps) {
      final title = 'Hello $keep';
      expect(pair(title, 'Adele').$2, title, reason: keep);
    }
    // An unbalanced bracket is left alone rather than eating the title.
    expect(pair('Hello (Official', 'Adele').$2, 'Hello (Official');
  });

  test('trailing upload parts after a dash are dropped', () {
    expect(
      pair('Adele - Hello - Official Video', ''),
      some('Adele', 'Hello'),
    );
    expect(
      pair('Adele - Hello - Lyrics Video', ''),
      some('Adele', 'Hello'),
    );
  });

  test('placeholder artists are missing', () {
    const placeholders = [
      '',
      '  ',
      'Unknown',
      'unknown artist',
      'Unknown Artist',
      '<unknown>',
      '<Unknown>',
      'Various Artists',
      'VA',
      'va',
      'N/A',
      'n/a',
    ];
    for (final placeholder in placeholders) {
      expect(isPlaceholderArtist(placeholder), isTrue, reason: placeholder);
      expect(pair('Hello', placeholder), (null, 'Hello'));
    }
    expect(isPlaceholderArtist('Vance Joy'), isFalse);
    expect(isPlaceholderArtist('Unknown Mortal Orchestra'), isFalse);
  });

  test('variants strip features, trailing groups and extra artists', () {
    const c = Cleaned(
      artist: 'Imagine Dragons, JID feat. Someone',
      title: 'Enemy (feat. JID) (From Arcane)',
    );
    final v = c.variants();
    expect(v[0], c);
    expect(v[1].title, 'Enemy (From Arcane)');
    expect(v[1].artist, 'Imagine Dragons, JID');
    expect(v[2].title, 'Enemy');
    final loose = c.loose();
    expect(loose.title, 'Enemy');
    expect(loose.artist, 'Imagine Dragons');
  });

  test('variants have no repeats', () {
    const c = Cleaned(artist: 'Djo', title: 'End Of Beginning');
    expect(c.variants(), [c]);
    expect(c.loose(), c);
  });

  test('feat forms are all removed', () {
    expect(stripFeat('Song (ft. Bob)'), 'Song');
    expect(stripFeat('Song [Feat. Bob] (Live)'), 'Song (Live)');
    expect(stripFeat('Song feat. Bob'), 'Song');
    expect(stripFeat('Song ft Bob'), 'Song');
    expect(stripFeat('Song featuring Bob'), 'Song');
    expect(stripFeat('Defeat'), 'Defeat');
    expect(stripFeat('Left Alone'), 'Left Alone');
  });

  test('trailing groups are stripped only when something is left', () {
    expect(
      stripTrailingGroup('Behka Re (Jawani Phir Nahi Ani 2)'),
      'Behka Re',
    );
    expect(stripTrailingGroup('Song [Live]'), 'Song');
    expect(stripTrailingGroup('(Only)'), '(Only)');
    expect(stripTrailingGroup('Plain'), 'Plain');
  });

  test('first artist splits on commas, ampersands and x', () {
    expect(firstArtist('A, B'), 'A');
    expect(firstArtist('A & B'), 'A');
    expect(firstArtist('A x B'), 'A');
    expect(firstArtist('Xzibit'), 'Xzibit');
    expect(firstArtist('Alex Turner'), 'Alex Turner');
  });

  test('typed queries split at the first dash', () {
    expect(splitQuery('Djo - End Of Beginning'), (
      artist: 'Djo',
      title: 'End Of Beginning',
    ));
    expect(splitQuery('Djo – End - Of'), (artist: 'Djo', title: 'End - Of'));
    expect(splitQuery('End Of Beginning'), isNull);
    expect(splitQuery(' - x'), isNull);
  });

  test('normalisation and similarity', () {
    expect(normalize("Don't Stop (Me Now)!"), 'dont stop me now');
    expect(normalize('  A   B '), 'a b');
    expect(similar('Imagine Dragons, JID', 'imagine dragons'), isTrue);
    expect(similar('Djo', ''), isFalse);
    expect(similar('Djo', 'Adele'), isFalse);
  });

  test('nothing left falls back to the original text', () {
    expect(pair('(Official Video)', 'Adele').$2, '(Official Video)');
    expect(pair('', 'Adele').$2, '');
  });

  test('match score: exact beats similar, other artists are rejected', () {
    const wanted = [Cleaned(artist: 'Djo', title: 'End Of Beginning')];
    expect(matchScore('End Of Beginning', 'Djo', wanted), 70);
    expect(matchScore('End Of Beginning', 'Joe Keery', wanted), 40);
    expect(matchScore('End Of Beginning (Live)', 'Djo', wanted), 40);
    expect(matchScore('End Of Beginning (Live)', 'Djo, JID', wanted), 25);
    expect(matchScore('End Of Beginning Remix', 'Someone Else', wanted), isNull);
    expect(matchScore('Another Song', 'Djo', wanted), isNull);
  });
}
