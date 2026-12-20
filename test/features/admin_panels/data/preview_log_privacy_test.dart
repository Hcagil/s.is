@Tags(['vmservice'])
library;

import 'dart:developer';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_session.dart';
import 'package:sis/features/admin_panels/data/preview_server.dart';
import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/data/mock_delta.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import '../../../support/preview_fixture.dart';
import '../../../support/preview_http.dart';
import '../../../support/preview_zip.dart';

// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

late VmService svc;
final records = <LogRecord>[];

String all() => records
    .map(
      (r) =>
          '${r.loggerName?.valueAsString} ${r.message?.valueAsString} ${r.error?.valueAsString}',
    )
    .join('\n');

Future<void> main() async {
  setUpAll(() async {
    final uri = (await Service.getInfo()).serverWebSocketUri;
    if (uri == null) fail('run with flutter test --enable-vmservice');
    svc = await vmServiceConnectUri(uri.toString());
    svc.onLoggingEvent.listen((e) => records.add(e.logRecord!));
    await svc.streamListen(EventStreams.kLogging);
  });

  tearDownAll(() => svc.dispose());

  test('preview logs hold no token, path or file name', () async {
    final rootDir = Directory.systemTemp.createTempSync('plog_');
    addTearDown(() => rootDir.deleteSync(recursive: true));
    Directory('${rootDir.path}/admin_files/in').createSync(recursive: true);
    Future<Directory> root() async => rootDir;

    Future<String> zipIn(String name) async {
      final path = '${rootDir.path}/admin_files/in/$name';
      await File(path).writeAsBytes(pzBuild(previewFixtureEntries()));
      return path;
    }

    final zip = await zipIn('secret-name.zip');
    final h = await PreviewSession.open(zip, root: root);
    final token = h.entryUri.pathSegments.first;
    final port = h.entryUri.port;

    await rawRequest(
      port,
      path: '/wrongtoken/index.html',
      host: '127.0.0.1:$port',
    );
    await rawRequest(
      port,
      method: 'POST',
      path: '/$token/index.html',
      host: '127.0.0.1:$port',
    );
    await rawRequest(port, path: '/$token/index.html', host: 'evil.test');

    final viewRoot = '${rootDir.path}/v2';
    await Directory(viewRoot).create(recursive: true);
    final b = await unpackPreview(zipPath: zip, viewRoot: viewRoot);
    final s2 = await PreviewServer.start(
      b,
      onError: () {},
      readFile: (p) async => throw FileSystemException('boom', p),
    );
    await rawRequest(
      s2.port,
      path: '/${s2.token}/main.dart.js',
      host: '127.0.0.1:${s2.port}',
    );
    await s2.stop();

    try {
      await mergeMockDelta(
        currentZip: zip,
        deltaZip: zip,
        base: '0' * 64,
        outZip: '${rootDir.path}/admin_files/in/out.zip',
        workRoot: '${rootDir.path}/mrg',
      );
    } on PreviewRefused catch (_) {}

    await h.close();
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final text = all();
    // ignore: avoid_print
    print('LOGS ${records.length}: $text');
    expect(
      records.any((r) => r.loggerName?.valueAsString == 'sis.preview'),
      isTrue,
    );
    expect(text.contains(token), isFalse);
    expect(text.contains(s2.token), isFalse);
    expect(text.contains('secret-name'), isFalse);
    expect(text.contains(rootDir.path), isFalse);
    expect(text.contains(b.dir), isFalse);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
