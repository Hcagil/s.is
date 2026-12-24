import 'dart:async';
import 'dart:io' show HttpDate;
import 'dart:math' show min;

import 'package:http/http.dart' as http;

import '../core/send_moved.dart';

/// The moment until which the server asked this phone to wait (Retry-After);
/// shared by all requests, because the limit is per phone.
DateTime? _notBefore;

/// How long the server still wants this phone to wait, or null.
Duration? retryAfterLeft() {
  final left = _notBefore?.difference(DateTime.now());
  return left == null || left.isNegative ? null : left;
}

DateTime? _until(String header) {
  final seconds = int.tryParse(header.trim());
  if (seconds != null && seconds >= 0) {
    return DateTime.now().add(Duration(seconds: seconds));
  }
  try {
    return HttpDate.parse(header);
  } catch (_) {
    return null;
  }
}

/// The app's HTTP client: remembers Retry-After, tells the send queue when
/// an upload moves, and keeps a rate-limited sign-in renewal from ending the
/// session.
final class SisHttpClient extends http.BaseClient {
  SisHttpClient(this._inner);

  final http.Client _inner;

  @override
  void close() => _inner.close();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final moved = Zone.current[sendMovedKey] as void Function()?;
    final response = await _inner.send(
      moved != null && request is http.MultipartRequest
          ? _WatchedUpload(request, moved)
          : request,
    );
    moved?.call();

    final asked = response.headers['retry-after'];
    if (asked != null &&
        (response.statusCode == 429 || response.statusCode == 503)) {
      _notBefore = _until(asked) ?? _notBefore;
    }

    if (response.statusCode == 429 &&
        request.url.path.endsWith('/auth/v1/token') &&
        request.url.queryParameters['grant_type'] == 'refresh_token') {
      // The auth SDK signs the person out on any answer below 500; an exception it retries.
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw http.ClientException(
        'sign-in renewal: too many requests',
        request.url,
      );
    }
    return response;
  }
}

/// An upload that reports each piece the network takes.
class _WatchedUpload extends http.BaseRequest {
  _WatchedUpload(this._upload, this._moved)
    : super(_upload.method, _upload.url) {
    contentLength = _upload.contentLength;
    followRedirects = _upload.followRedirects;
    maxRedirects = _upload.maxRedirects;
    persistentConnection = _upload.persistentConnection;
  }

  final http.MultipartRequest _upload;
  final void Function() _moved;

  @override
  http.ByteStream finalize() {
    // First: this sets the upload's content-type header.
    final body = _upload.finalize();
    headers.addAll(_upload.headers);
    super.finalize();
    return http.ByteStream(_pieces(body));
  }

  /// The network takes a piece only when it has room, so each piece taken is
  /// progress.
  Stream<List<int>> _pieces(Stream<List<int>> body) async* {
    const size = 32 * 1024;
    await for (final chunk in body) {
      for (var at = 0; at < chunk.length; at += size) {
        yield chunk.sublist(at, min(at + size, chunk.length));
        _moved();
      }
    }
  }
}
