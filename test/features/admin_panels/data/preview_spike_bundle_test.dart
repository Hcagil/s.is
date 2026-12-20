import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_server.dart';

import '../../../support/preview_fixture.dart';
import '../../../support/preview_http.dart';

void main() {
  test(
    'the real spike bundle unpacks and every file is served byte-for-byte',
    () async {
      final root = Directory.systemTemp.createTempSync('pv_');
      try {
        final bundle = await makeSpikeBundle(root);
        if (bundle == null) {
          markTestSkipped(
            'spike bundle missing: copy the trimmed web build to .dart_tool/spike_web or set SPIKE_WEB_DIR',
          );
          return;
        }

        expect(bundle.files.length, greaterThan(20));
        expect(bundle.files.length, lessThanOrEqualTo(64));

        final server = await PreviewServer.start(bundle, onError: () {});
        final port = server.port;
        final token = server.token;

        for (final entry in bundle.files.entries) {
          final name = entry.key;
          final path = entry.value;

          final resp = await rawRequest(
            port,
            method: 'GET',
            path: '/$token/$name',
            host: '127.0.0.1:$port',
          );

          expect(resp.status, 200, reason: 'Failed for $name');

          if (name == 'index.html') {
            final text = resp.text;
            expect(
              text.contains('<base href="/$token/">'),
              isTrue,
              reason: 'index.html missing base href',
            );
            expect(
              text.contains('/__sis_preview__/'),
              isFalse,
              reason: 'index.html contains old base href',
            );
          } else {
            final expectedBytes = File(path).readAsBytesSync();
            expect(
              resp.body,
              expectedBytes,
              reason: 'File $name does not match expected bytes',
            );
          }
        }

        await server.stop();
      } finally {
        root.deleteSync(recursive: true);
      }
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );
}
