// The little HTTP that both lyrics services share.
//
// A port of the desktop app's `src/lyrics/http.rs`.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// How long any one lyrics request may take.
const Duration lyricsRequestTimeout = Duration(seconds: 8);

/// The largest answer read: the YouTube Music lyrics page is about 640 KB.
const int lyricsMaxBody = 4 * 1024 * 1024;

/// What a request came back with, whatever the status.
class HttpReply {
  const HttpReply(this.status, this.body);

  final int status;
  final String body;
}

/// Sends [request] and reads at most [limit] bytes of the answer. Error
/// statuses come back as replies, so a 404 or a 429 can be told apart from a
/// network failure; null means the request or the read failed, timed out, was
/// redirected or was too big. Redirects are not followed.
Future<HttpReply?> sendLyricsRequest(
  http.Client client,
  http.Request request, {
  int limit = lyricsMaxBody,
  Duration timeout = lyricsRequestTimeout,
}) async {
  if (request.url.scheme != 'https') return null;
  request.followRedirects = false;
  try {
    return await Future(() async {
      final response = await client.send(request);
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        bytes.addAll(chunk);
        if (bytes.length > limit) return null;
      }
      return HttpReply(
        response.statusCode,
        utf8.decode(bytes, allowMalformed: true),
      );
    }).timeout(timeout);
  } catch (_) {
    // No connection, a timeout, a reset, a bad certificate: all the same to
    // the caller, which treats it as "could not ask".
    return null;
  }
}
