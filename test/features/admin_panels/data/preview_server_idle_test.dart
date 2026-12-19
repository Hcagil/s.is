import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_server.dart';
import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import '../../../support/preview_fixture.dart';
import '../../../support/preview_http.dart';
import '../../../support/preview_zip.dart';

void main() {
  late Directory root;
  late PreviewBundle bundle;
  late PreviewServer s;

  Future<String> t() => Future.value(s.token);
  Future<String> h() => Future.value('127.0.0.1:${s.port}');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pv_');
    bundle = await makePreviewBundle(root);
    s = await PreviewServer.start(bundle, onError: () {});
  });

  tearDown(() async {
    await s.stop();
    await s.stop(); // idempotent
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'a connection that sends nothing is closed by the server within 36 s',
    () async {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, s.port);
      final completer = Completer<void>();
      socket.listen(
        (_) {},
        onDone: () => completer.complete(),
        onError: (_) => completer.complete(),
      );
      final sw = Stopwatch()..start();
      await completer.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () => fail('server kept a silent connection open for 45 s'),
      );
      sw.stop();
      expect(sw.elapsed.inSeconds, greaterThanOrEqualTo(10));
      expect(sw.elapsed.inSeconds, lessThan(36));
      socket.destroy();
    },
    timeout: const Timeout(Duration(seconds: 70)),
  );

  test('a keep-alive connection that went idle after a response is closed within 36 s', () async {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, s.port);
    final completer = Completer<void>();
    final builder = BytesBuilder();
    socket.listen(
      (data) {
        builder.add(data);
        if (String.fromCharCodes(builder.toBytes()).contains('HTTP/1.1 200')) {
          // response received, start idle timer
          if (!completer.isCompleted) {
            // do nothing here; idle will be detected by socket.done
          }
        }
      },
      onDone: () => completer.complete(),
      onError: (_) => completer.complete(),
    );

    final request =
        'GET /${await t()}/index.html HTTP/1.1\r\n'
        'Host: 127.0.0.1:${s.port}\r\n\r\n';
    socket.write(request);

    // wait until we see the 200 response
    await Future.doWhile(() async {
      await Future.delayed(const Duration(milliseconds: 50));
      return !String.fromCharCodes(builder.toBytes()).contains('HTTP/1.1 200');
    });

    final sw = Stopwatch()..start();
    await completer.future.timeout(
      const Duration(seconds: 45),
      onTimeout: () =>
          fail('server kept a keep-alive connection open for 45 s'),
    );
    sw.stop();
    expect(sw.elapsed.inSeconds, greaterThanOrEqualTo(10));
    expect(sw.elapsed.inSeconds, lessThan(36));
    socket.destroy();
  }, timeout: const Timeout(Duration(seconds: 70)));
}
