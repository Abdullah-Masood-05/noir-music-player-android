import 'package:audio_service/audio_service.dart' show AudioProcessingState;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:noir_player/core/services/playback_recovery.dart';

void main() {
  late DateTime now;
  late RecoveryPolicy policy;
  var position = Duration.zero;

  setUp(() {
    now = DateTime(2026);
    position = Duration.zero;
    policy = RecoveryPolicy(now: () => now);
  });

  void wait(int seconds) => now = now.add(Duration(seconds: seconds));

  /// [seconds] of one tick a second; true if any of them reported a stall.
  bool run(int seconds, {bool moving = true, bool expected = true}) {
    var stalled = false;
    for (var i = 0; i < seconds; i++) {
      wait(1);
      if (moving) position += const Duration(seconds: 1);
      stalled =
          policy.tick(expected: expected, ready: moving, position: position) ||
          stalled;
    }
    return stalled;
  }

  group('RecoveryPolicy', () {
    test('backs off up to 10 seconds', () {
      final delays = [
        for (var i = 0; i < 7; i++)
          policy.onFailure(local: false)!.inSeconds,
      ];
      expect(delays, [1, 2, 4, 8, 10, 10, 10]);
    });

    test('gives up after three minutes of failing', () {
      var reloads = 0;
      while (policy.onFailure(local: false) != null) {
        reloads++;
        wait(10);
        expect(reloads, lessThan(100));
      }
      expect(reloads, 18);
      // And stays given up.
      expect(policy.onFailure(local: false), isNull);
    });

    test('limits the attempts even if no time passes', () {
      var reloads = 0;
      while (policy.onFailure(local: false) != null) {
        reloads++;
        expect(reloads, lessThan(100));
      }
      expect(reloads, RecoveryPolicy.maxAttempts);
    });

    test('a file on the phone gets one quick attempt', () {
      expect(policy.onFailure(local: true), RecoveryPolicy.localDelay);
      expect(policy.onFailure(local: true), isNull);
    });

    test('30 seconds of healthy playback earns a fresh budget', () {
      policy.onFailure(local: true);
      run(20);
      expect(policy.onFailure(local: true), isNull);
      run(32);
      expect(policy.onFailure(local: true), isNotNull);
    });

    test('healthy time must be in one piece', () {
      policy.onFailure(local: true);
      run(20);
      run(1, moving: false);
      run(20);
      expect(policy.onFailure(local: true), isNull);
    });

    test('a new request from the person resets the budget', () {
      policy.onFailure(local: true);
      policy.reset();
      expect(policy.onFailure(local: true), isNotNull);
    });

    test('45 seconds without progress is a stall', () {
      run(5);
      expect(run(44, moving: false), isFalse);
      expect(run(2, moving: false), isTrue);
      // Not again at once.
      expect(run(10, moving: false), isFalse);
    });

    test('paused or finished is not a stall', () {
      run(5);
      expect(run(200, moving: false, expected: false), isFalse);
    });
  });

  group('publishedState', () {
    ({AudioProcessingState state, bool playing}) published(
      ProcessingState player, {
      bool playing = true,
      bool live = true,
      bool recovering = false,
      bool intent = true,
    }) => publishedState(
      player,
      playing: playing,
      live: live,
      recovering: recovering,
      intent: intent,
    );

    test('follows the player while all is well', () {
      expect(published(ProcessingState.ready), (
        state: AudioProcessingState.ready,
        playing: true,
      ));
      expect(published(ProcessingState.completed).state,
          AudioProcessingState.completed);
    });

    test('is never idle while something is loaded', () {
      for (final playing in [true, false]) {
        for (final intent in [true, false]) {
          for (final recovering in [true, false]) {
            expect(
              published(
                ProcessingState.idle,
                playing: playing,
                intent: intent,
                recovering: recovering,
              ).state,
              isNot(AudioProcessingState.idle),
            );
          }
        }
      }
    });

    test('shows buffering and playing while recovering', () {
      for (final player in ProcessingState.values) {
        expect(published(player, playing: false, recovering: true), (
          state: AudioProcessingState.buffering,
          playing: true,
        ));
      }
    });

    test('shows paused after giving up', () {
      expect(published(ProcessingState.idle, playing: false, intent: false), (
        state: AudioProcessingState.ready,
        playing: false,
      ));
    });

    test('is idle after a deliberate stop', () {
      expect(published(ProcessingState.idle, playing: false, live: false), (
        state: AudioProcessingState.idle,
        playing: false,
      ));
    });
  });

  group('ReconnectingNotice', () {
    late ReconnectingNotice notice;
    const song = 'song';

    setUp(() => notice = ReconnectingNotice(now: () => now));

    bool update(
      ProcessingState state, {
      Object? source = song,
      bool stream = true,
      bool wanted = true,
      bool armed = true,
      bool recovering = false,
    }) => notice.update(
      source: source,
      stream: stream,
      wanted: wanted,
      armed: armed,
      recovering: recovering,
      state: state,
    );

    void load() => expect(update(ProcessingState.ready), isFalse);

    test('buffering is mentioned only after 2 seconds', () {
      load();
      expect(update(ProcessingState.buffering), isFalse);
      wait(1);
      expect(update(ProcessingState.buffering), isFalse);
      wait(1);
      expect(update(ProcessingState.buffering), isTrue);
    });

    test('short rebuffering is never mentioned', () {
      load();
      for (var i = 0; i < 5; i++) {
        expect(update(ProcessingState.buffering), isFalse);
        wait(1);
        expect(update(ProcessingState.buffering), isFalse);
        expect(update(ProcessingState.ready), isFalse);
        wait(1);
      }
    });

    test('recovery shows at once and stays until audio is back', () {
      load();
      expect(update(ProcessingState.idle, recovering: true), isTrue);
      expect(update(ProcessingState.loading, recovering: true), isTrue);
      expect(update(ProcessingState.ready, recovering: true), isTrue);
      // Between one attempt and the next.
      expect(update(ProcessingState.idle), isTrue);
      expect(update(ProcessingState.buffering), isTrue);
      expect(update(ProcessingState.idle, recovering: true), isTrue);
      expect(update(ProcessingState.ready), isFalse);
    });

    test('never for a file on the phone', () {
      update(ProcessingState.ready, stream: false);
      update(ProcessingState.buffering, stream: false);
      wait(10);
      expect(update(ProcessingState.buffering, stream: false), isFalse);
      expect(
        update(ProcessingState.idle, stream: false, recovering: true),
        isFalse,
      );
    });

    test('never when paused, stopped or given up', () {
      load();
      expect(update(ProcessingState.idle, recovering: true), isTrue);
      expect(update(ProcessingState.idle, wanted: false), isFalse);
      update(ProcessingState.buffering, wanted: false);
      wait(10);
      expect(update(ProcessingState.buffering, wanted: false), isFalse);
      // The wait while paused doesn't count after resuming.
      expect(update(ProcessingState.buffering), isFalse);
    });

    test('not once the song has completed', () {
      load();
      expect(update(ProcessingState.idle, recovering: true), isTrue);
      expect(update(ProcessingState.completed), isFalse);
    });

    test('never during a first load', () {
      update(ProcessingState.loading, armed: false);
      update(ProcessingState.buffering, armed: false);
      wait(10);
      expect(update(ProcessingState.buffering, armed: false), isFalse);
      // Loaded into the player but not yet heard.
      update(ProcessingState.buffering);
      wait(10);
      expect(update(ProcessingState.buffering), isFalse);
    });

    test('a change of song takes it down', () {
      load();
      expect(update(ProcessingState.idle, recovering: true), isTrue);
      expect(update(ProcessingState.buffering, source: 'next'), isFalse);
      wait(10);
      expect(update(ProcessingState.buffering, source: 'next'), isFalse);
    });
  });
}
