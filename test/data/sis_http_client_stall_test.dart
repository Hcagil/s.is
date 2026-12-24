// ignore_for_file: unused_local_variable
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:sis/data/failures.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/sis_http_client.dart';

class Wire extends http.BaseClient {
  bool aborted = false;
  int pieces = 0;
  StreamSubscription<List<int>>? body;
  final Completer<http.StreamedResponse> answer = Completer();
  Duration? takeEvery;
  http.StreamedResponse Function()? respond;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request is http.Abortable && request.abortTrigger != null) {
      request.abortTrigger!.then((_) {
        aborted = true;
        body?.cancel();
        if (!answer.isCompleted) {
          answer.completeError(http.RequestAbortedException(request.url));
        }
      });
    }

    body = request.finalize().listen(
      (chunk) {
        pieces++;
        body!.pause();
        if (takeEvery != null) {
          Timer(takeEvery!, () => body!.resume());
        }
      },
      onDone: () {
        if (respond != null) {
          answer.complete(respond!());
        }
      },
    );

    return answer.future;
  }
}

/// Runs [body] on fake time, lets real time take turns (a stream's end waits
/// for a future that completes in real time), then runs the returned checks.
Future<void> fakeThenCheck(
  void Function() Function(FakeAsync async) body,
) async {
  final async = FakeAsync();
  late void Function() check;
  async.run((a) => check = body(a));
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
    async.flushMicrotasks();
  }
  check();
}

void main() {
  const url = 'http://x.test';
  const storagePath = '/storage/v1/object/a/b';
  const restPath = '/rest/v1/messages';

  test('an upload that stops moving ends at 2 minutes and is aborted', () {
    fakeAsync((async) {
      final wire = Wire();
      final client = SisHttpClient(wire);
      final req = http.MultipartRequest('POST', Uri.parse('$url$storagePath'));
      req.files.add(
        http.MultipartFile.fromBytes(
          'file',
          List.filled(4 * 1024 * 1024, 7),
          filename: 'a',
        ),
      );

      bool done = false;
      int? status;
      List<int>? bytes;
      Object? error;

      client
          .send(req)
          .then(
            (r) async {
              status = r.statusCode;
              bytes = await r.stream.toBytes();
              done = true;
            },
            onError: (e) {
              error = e;
            },
          );

      async.elapse(const Duration(minutes: 1, seconds: 55));
      async.flushMicrotasks();
      expect(error, isNull);
      expect(wire.aborted, isFalse);

      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();

      expect(error, isA<TimeoutException>());
      expect(wire.aborted, isTrue);
      expect(readableFailure(error!), isA<NetworkFailure>());
      expect((readableFailure(error!) as NetworkFailure).retryable, isTrue);
    });
  });

  test('a request that is never answered ends at 2 minutes and is aborted', () {
    fakeAsync((async) {
      final wire = Wire();
      wire.takeEvery = const Duration(seconds: 1);
      final client = SisHttpClient(wire);
      final req = http.Request('POST', Uri.parse('$url$restPath'));
      req.body = '{}';

      bool done = false;
      int? status;
      List<int>? bytes;
      Object? error;

      client
          .send(req)
          .then(
            (r) async {
              status = r.statusCode;
              bytes = await r.stream.toBytes();
              done = true;
            },
            onError: (e) {
              error = e;
            },
          );

      async.elapse(const Duration(minutes: 1, seconds: 55));
      async.flushMicrotasks();
      expect(error, isNull);
      expect(wire.aborted, isFalse);

      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();

      expect(error, isA<TimeoutException>());
      expect(wire.aborted, isTrue);
      expect(readableFailure(error!), isA<NetworkFailure>());
      expect((readableFailure(error!) as NetworkFailure).retryable, isTrue);
    });
  });

  test('a slow upload that still moves is never cut', () {
    return fakeThenCheck((async) {
      final wire = Wire();
      wire.takeEvery = const Duration(seconds: 90);
      wire.respond = () => http.StreamedResponse(Stream.value([1]), 201);
      final client = SisHttpClient(wire);
      final req = http.MultipartRequest('POST', Uri.parse('$url$storagePath'));
      req.files.add(
        http.MultipartFile.fromBytes(
          'file',
          List.filled(4 * 1024 * 1024, 7),
          filename: 'a',
        ),
      );

      bool done = false;
      int? status;
      List<int>? bytes;
      Object? error;

      client
          .send(req)
          .then(
            (r) async {
              status = r.statusCode;
              bytes = await r.stream.toBytes();
              done = true;
            },
            onError: (e) {
              error = e;
            },
          );

      var steps = 0;
      for (var i = 0; i < 1080; i++) {
        steps++;
        async.elapse(const Duration(seconds: 10));
        async.flushMicrotasks();
        if (done || error != null) break;
      }

      return () {
        expect(error, isNull);
        expect(wire.aborted, isFalse);
        expect(status, 201);
        expect(
          steps,
          greaterThan(18),
          reason: 'the upload has to outlast the limit to prove anything',
        );
        expect(bytes, [1]);
      };
    });
  });

  test('a slow answer that still arrives is never cut', () {
    return fakeThenCheck((async) {
      final wire = Wire();
      wire.takeEvery = const Duration(seconds: 1);
      wire.respond = () {
        final answer = StreamController<List<int>>();
        for (var i = 0; i < 4; i++) {
          Timer(Duration(seconds: 90 * (i + 1)), () {
            answer.add([i]);
            if (i == 3) answer.close();
          });
        }
        return http.StreamedResponse(answer.stream, 200);
      };
      final client = SisHttpClient(wire);
      final req = http.Request('GET', Uri.parse('$url$restPath'));

      bool done = false;
      int? status;
      List<int>? bytes;
      Object? error;

      client
          .send(req)
          .then(
            (r) async {
              status = r.statusCode;
              bytes = await r.stream.toBytes();
              done = true;
            },
            onError: (e) {
              error = e;
            },
          );

      async.elapse(const Duration(minutes: 7));
      async.flushMicrotasks();

      return () {
        expect(error, isNull);
        expect(wire.aborted, isFalse);
        expect(status, 200);
        expect(bytes, [0, 1, 2, 3]);
      };
    });
  });

  test('an answer that stops half way ends at 2 minutes', () {
    return fakeThenCheck((async) {
      final wire = Wire();
      final controller = StreamController<List<int>>();
      wire.takeEvery = const Duration(seconds: 1);
      wire.respond = () => http.StreamedResponse(controller.stream, 200);
      final client = SisHttpClient(wire);
      final req = http.Request('GET', Uri.parse('$url$restPath'));

      bool done = false;
      int? status;
      List<int>? bytes;
      Object? error;

      client
          .send(req)
          .then(
            (r) async {
              status = r.statusCode;
              bytes = await r.stream.toBytes();
              done = true;
            },
            onError: (e) {
              error = e;
            },
          )
          .catchError((Object e) {
            error = e;
          });

      async.flushMicrotasks();
      controller.add([1, 2, 3]);
      async.flushMicrotasks();

      async.elapse(const Duration(minutes: 1, seconds: 55));
      async.flushMicrotasks();
      expect(error, isNull);
      expect(wire.aborted, isFalse);

      async.elapse(const Duration(seconds: 10));
      async.flushMicrotasks();

      return () {
        expect(error, isA<TimeoutException>());
        expect(wire.aborted, isTrue);
        expect(readableFailure(error!), isA<NetworkFailure>());
        expect((readableFailure(error!) as NetworkFailure).retryable, isTrue);
      };
    });
  });
}
