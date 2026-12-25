/// The rules for getting playback going again after the player fails or
/// stalls, and for what the system media session is told meanwhile. Pure, so
/// they can be tested without a player.
library;

import 'dart:math' as math;

import 'package:audio_service/audio_service.dart' show AudioProcessingState;
import 'package:just_audio/just_audio.dart' show ProcessingState;

/// When to reload after a failure, when to give up, and when playback counts
/// as stalled or healthy again.
class RecoveryPolicy {
  RecoveryPolicy({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// Waits before the first reloads of a stream; the last one repeats.
  static const delays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 10),
  ];

  /// A file on the phone that fails gets one quick attempt only.
  static const localDelay = Duration(milliseconds: 500);

  /// A stream is retried this long, and at most [maxAttempts] times.
  static const giveUpAfter = Duration(minutes: 3);
  static const maxAttempts = 30;

  /// Playback this long without trouble earns a fresh budget.
  static const healthyAfter = Duration(seconds: 30);

  /// No progress this long while meant to be playing is a stall.
  static const stallAfter = Duration(seconds: 45);

  int _attempts = 0;
  DateTime? _failingSince;
  DateTime? _healthySince;
  DateTime? _movedAt;
  Duration? _position;

  /// Reloads asked for since the budget was last reset.
  int get attempts => _attempts;

  /// A failure: how long to wait before reloading, or null to give up.
  /// [local] is a file on the phone.
  Duration? onFailure({required bool local}) {
    _healthySince = null;
    _movedAt = null;
    final since = _failingSince ??= _now();
    final spent = local
        ? _attempts >= 1
        : _attempts >= maxAttempts || _now().difference(since) >= giveUpAfter;
    if (spent) return null;
    final delay = local
        ? localDelay
        : delays[math.min(_attempts, delays.length - 1)];
    _attempts++;
    return delay;
  }

  /// Call about once a second. [expected] is whether audio should be coming
  /// out, [ready] whether the player says it is. True when it has stalled.
  bool tick({
    required bool expected,
    required bool ready,
    required Duration position,
  }) {
    final moved = _position != null && position != _position;
    _position = position;
    if (!expected) {
      _healthySince = null;
      _movedAt = null;
      return false;
    }
    final now = _now();
    if (ready && moved) {
      _movedAt = now;
      final healthy = _healthySince ??= now;
      if (now.difference(healthy) >= healthyAfter) {
        _attempts = 0;
        _failingSince = null;
      }
      return false;
    }
    _healthySince = null;
    final still = _movedAt ??= now;
    if (now.difference(still) < stallAfter) return false;
    _movedAt = now;
    return true;
  }

  /// The person asked for something new: a fresh budget.
  void reset() {
    _attempts = 0;
    _failingSince = null;
    _healthySince = null;
    _movedAt = null;
    _position = null;
  }
}

/// Whether the UI should say a stream is reconnecting: it has gone silent
/// although the person wants to hear it.
class ReconnectingNotice {
  ReconnectingNotice({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// Rebuffering shorter than this goes unmentioned.
  static const bufferingAfter = Duration(seconds: 2);

  Object? _source;
  bool _loaded = false;
  DateTime? _bufferingSince;
  bool _shown = false;

  /// Call on every change and about once a second, as time alone can turn the
  /// notice on. [source] identifies what is loaded, [stream] is false for a
  /// file on the phone, [wanted] that audio should be coming out, [armed] that
  /// no new source is being loaded, [recovering] that a reload is under way.
  bool update({
    required Object? source,
    required bool stream,
    required bool wanted,
    required bool armed,
    required bool recovering,
    required ProcessingState state,
  }) {
    if (!identical(source, _source)) {
      _source = source;
      _loaded = false;
      _bufferingSince = null;
      _shown = false;
    }
    final audible = armed && !recovering && state == ProcessingState.ready;
    if (audible) _loaded = true;

    if (source == null ||
        !stream ||
        !wanted ||
        !armed ||
        audible ||
        state == ProcessingState.completed) {
      _bufferingSince = null;
      return _shown = false;
    }
    if (recovering) {
      _bufferingSince = null;
      return _shown = true;
    }
    // The player retries by itself while buffering, before any error.
    if (_loaded && state == ProcessingState.buffering) {
      final since = _bufferingSince ??= _now();
      if (_now().difference(since) >= bufferingAfter) _shown = true;
    } else {
      _bufferingSince = null;
    }
    // Once shown it stays until audio is back, so it doesn't blink between
    // attempts.
    return _shown;
  }
}

/// The processing state and playing flag to publish to audio_service.
///
/// `idle` makes the Android service drop the media session and notification
/// and stop itself, so it is published only when nothing is [live]: before
/// anything was loaded, or after a deliberate stop or clear. While
/// [recovering], the session stays in "buffering, playing".
({AudioProcessingState state, bool playing}) publishedState(
  ProcessingState player, {
  required bool playing,
  required bool live,
  required bool recovering,
  required bool intent,
}) {
  if (live && recovering) {
    return (state: AudioProcessingState.buffering, playing: true);
  }
  if (live && player == ProcessingState.idle) {
    // Failed and not yet taken up, or stopped to release the player.
    return playing && intent
        ? (state: AudioProcessingState.buffering, playing: true)
        : (state: AudioProcessingState.ready, playing: false);
  }
  final state = switch (player) {
    ProcessingState.idle => AudioProcessingState.idle,
    ProcessingState.loading => AudioProcessingState.loading,
    ProcessingState.buffering => AudioProcessingState.buffering,
    ProcessingState.ready => AudioProcessingState.ready,
    ProcessingState.completed => AudioProcessingState.completed,
  };
  return (state: state, playing: playing);
}
