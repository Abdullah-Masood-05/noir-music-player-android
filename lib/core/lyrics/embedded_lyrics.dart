// Lyrics stored in a song's own tags: ID3 `USLT` (MP3), Vorbis `LYRICS`
// (FLAC, Ogg, Opus) and MP4 `©lyr` (M4A), through the pure-Dart
// `audio_metadata_reader` package (MIT). Only the tag area of the file is read,
// never the audio, and never the cover art.

import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart'
    show readMetadata;

/// The lyrics text in the tags of [path], or null when there is none, the file
/// is not readable or its format is not one the reader knows. Never throws.
/// Runs on a short-lived isolate, so a slow disk cannot drop frames.
Future<String?> readEmbeddedLyrics(String path) async {
  try {
    if (!await File(path).exists()) return null;
    final text = await Isolate.run(() => readMetadata(File(path)).lyrics);
    return text == null || text.trim().isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}
