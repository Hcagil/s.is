import 'dart:async';
import 'dart:io' show HttpDate;
import 'dart:math' show min;

import 'package:http/http.dart' as http;

/// The moment until which the server asked this phone to wait (Retry-After).
/// One value for all requests is intended: the limit is per phone.
DateTime? _notBefore;

/// How long the server still wants this phone to wait, or null.
Duration? retryAfterLeft() {
  final left = _notBefore?.difference(DateTime.now());
  return left == null || left.isNegative ? null : left;
}

/// The wait the server asks for (Retry-After): never negative, at most one
/// day. Null when the header cannot be read.
Duration? _asked(String header) {
  final seconds = int.tryParse(header.trim());
  if (seconds != null) {
    if (seconds < 0) return null;
    return Duration(seconds: seconds.clamp(0, Duration.secondsPerDay).toInt());
  }
  try {
    final left = HttpDate.parse(header).difference(DateTime.now());
    if (left.isNegative) return Duration.zero;
    return left > const Duration(days: 1) ? const Duration(days: 1) : left;
  } catch (_) {
    return null;
  }
}

/// The app's HTTP client: remembers Retry-After, ends a request in which
/// nothing moves, and keeps a rate-limited sign-in renewal from ending the
/// session.
final class SisHttpClient extends http.BaseClient {
  SisHttpClient(this._inner);

  /// How long a request may go without any byte moving before it is ended.
  /// Long on purpose: a slow network may still be emptying the phone's own
  /// send buffer, so a slow upload or answer that still moves is never cut.
  static const stall = Duration(minutes: 2);

  /// The longest wait between two sign-in renewals after "too many requests",
  /// also used when the server names none.
  static const renewalPause = Duration(minutes: 1);

  /// The shortest wait after a refused renewal, so that a Retry-After of 0 or
  /// 1 cannot cause a burst.
  static const renewalFloor = Duration(seconds: 10);

  final http.Client _inner;

  /// When the server last refused a sign-in renewal (429, or 503 with Retry-After), or null.
  DateTime? _refusedAt;

  /// How long to wait after that refusal before asking again.
  Duration _renewalWait = Duration.zero;

  @override
  void close() => _inner.close();

  /// The error a refused sign-in renewal gives the auth SDK.
  http.ClientException _renewalRefused(Uri url) =>
      http.ClientException('sign-in renewal: too many requests', url);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final renewal =
        request.url.path.endsWith('/auth/v1/token') &&
        request.url.queryParameters['grant_type'] == 'refresh_token';
    if (renewal &&
        _refusedAt != null &&
        DateTime.now().difference(_refusedAt!).abs() < _renewalWait) {
      throw _renewalRefused(request.url);
    }
    final abort = Completer<void>();
    final stalled = Completer<http.StreamedResponse>();

    void end() {
      if (!abort.isCompleted) abort.complete();
    }

    if (request case http.Abortable(:final abortTrigger?)) {
      // The caller's own way to end its request still works.
      unawaited(abortTrigger.whenComplete(end));
    }

    void onStall() {
      stalled.completeError(TimeoutException('nothing moved', stall));
      end();
    }

    var timer = Timer(stall, onStall);

    void moved() {
      if (!timer.isActive) return;
      timer.cancel();
      timer = Timer(stall, onStall);
    }

    final http.StreamedResponse response;
    try {
      // Future.any ignores the late error of the aborted request.
      response = await Future.any([
        _inner.send(_Watched(request, moved, abort.future)),
        stalled.future,
      ]);
    } finally {
      timer.cancel();
    }

    final refusedFor = response.headers['retry-after'];
    if (renewal &&
        (response.statusCode == 429 ||
            (response.statusCode == 503 && refusedFor != null))) {
      // Hold back the next renewal; the auth SDK's own retries would hit the limit again.
      final pause = refusedFor == null ? null : _asked(refusedFor);
      _refusedAt = DateTime.now();
      _renewalWait = pause == null || pause > renewalPause
          ? renewalPause
          : pause < renewalFloor
          ? renewalFloor
          : pause;
      if (response.statusCode == 429) {
        // The auth SDK signs the person out on any answer below 500; an exception it retries.
        unawaited(response.stream.drain<void>().catchError((_) {}));
        throw _renewalRefused(request.url);
      }
    }

    final asked = response.headers['retry-after'];
    final wait = asked == null ? null : _asked(asked);
    if (wait != null &&
        !renewal &&
        (response.statusCode == 429 || response.statusCode == 503)) {
      _notBefore = DateTime.now().add(wait);
    }

    return http.StreamedResponse(
      response.stream.timeout(
        stall,
        onTimeout: (sink) {
          sink
            ..addError(TimeoutException('nothing moved', stall))
            ..close();
          end();
        },
      ),
      response.statusCode,
      contentLength: response.contentLength,
      request: request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }
}

/// A request that reports each piece the network takes and can be aborted.
class _Watched extends http.BaseRequest with http.Abortable {
  _Watched(http.BaseRequest original, this._moved, this.abortTrigger)
    : _body = original.finalize(),
      super(original.method, original.url) {
    headers.addAll(original.headers);
    contentLength = original.contentLength;
    followRedirects = original.followRedirects;
    maxRedirects = original.maxRedirects;
    persistentConnection = original.persistentConnection;
  }

  final Stream<List<int>> _body;
  final void Function() _moved;

  @override
  final Future<void> abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_pieces(_body));
  }

  /// The network takes a piece only when it has room, so each piece taken is
  /// progress.
  Stream<List<int>> _pieces(Stream<List<int>> body) async* {
    const size = 64 * 1024;
    await for (final chunk in body) {
      for (var at = 0; at < chunk.length; at += size) {
        yield chunk.sublist(at, min(at + size, chunk.length));
        _moved();
      }
    }
  }
}
