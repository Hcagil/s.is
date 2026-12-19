import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_session.dart';
import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';

import '../../../support/preview_fixture.dart';
import '../../../support/preview_http.dart';
import '../../../support/preview_zip.dart';

void main() {
  late Directory tmp;
  Future<Directory> root() async => tmp;

  Future<String> zipIn(String name) async {
    final path = '${tmp.path}/admin_files/in/$name';
    await File(path).writeAsBytes(pzBuild(previewFixtureEntries()));
    return path;
  }

  List<FileSystemEntity> views() {
    final dir = Directory('${tmp.path}/admin_files/view');
    if (!dir.existsSync()) return [];
    return dir.listSync();
  }

  Future<bool> refused(int port) async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 2),
      );
      s.destroy();
      return false;
    } on SocketException {
      return true;
    }
  }

  // The port of a handle, or null when its server is already closed.
  int? portOf(PreviewHandle h) {
    try {
      return h.entryUri.port;
    } on HttpException {
      return null;
    }
  }

  final List<PreviewHandle> handles = [];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pvs_');
    await Directory('${tmp.path}/admin_files/in').create(recursive: true);
  });

  tearDown(() async {
    for (final h in handles) {
      try {
        await h.close();
      } catch (_) {}
    }
    handles.clear();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test(
    'open serves the entry page on loopback',
    () async {
      final h = await PreviewSession.open(await zipIn('a.zip'), root: root);
      handles.add(h);
      expect(h.entryUri.scheme, 'http');
      expect(h.entryUri.host, '127.0.0.1');
      expect(h.entryUri.port, greaterThan(0));
      expect(
        h.entryUri.path,
        matches(r'^/[^/]+/index\.html$'),
      );
      final resp = await rawRequest(
        h.entryUri.port,
        path: h.entryUri.path,
        host: '127.0.0.1:${h.entryUri.port}',
      );
      expect(resp.status, 200);
      final v = views();
      expect(v.length, 1);
      expect(v.first, isA<Directory>());
      expect(
        v.first.path.split(Platform.pathSeparator).last,
        matches(r'^[0-9a-f]{32}$'),
      );
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'a zip outside admin_files/in is refused as badSource',
    () async {
      final outsidePath = '${tmp.path}/a.zip';
      await File(outsidePath).writeAsBytes(pzBuild(previewFixtureEntries()));
      final outsideInPath = '${tmp.path}/admin_files/in/../a.zip';
      await File(outsideInPath).writeAsBytes(pzBuild(previewFixtureEntries()));

      await expectLater(
        PreviewSession.open(outsidePath, root: root),
        throwsA(
          isA<PreviewRefused>().having(
            (e) => e.reason,
            'reason',
            PreviewRefusal.badSource,
          ),
        ),
      );
      await expectLater(
        PreviewSession.open(outsideInPath, root: root),
        throwsA(
          isA<PreviewRefused>().having(
            (e) => e.reason,
            'reason',
            PreviewRefusal.badSource,
          ),
        ),
      );
      expect(views(), isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'close stops the server, then deletes the folder; a second close is fine',
    () async {
      final h = await PreviewSession.open(await zipIn('a.zip'), root: root);
      handles.add(h);
      final port = h.entryUri.port;
      await h.close();
      expect(await refused(port), isTrue);
      expect(views(), isEmpty);
      await h.close(); // idempotent
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'two quick opens leave one open preview',
    () async {
      final a = await zipIn('a.zip');
      final b = await zipIn('b.zip');
      final f1 = PreviewSession.open(a, root: root);
      final f2 = PreviewSession.open(b, root: root);
      final h1 = await f1;
      final h2 = await f2;
      handles.addAll([h1, h2]);

      final p1 = portOf(h1);
      expect(p1 == null || await refused(p1), isTrue);
      final resp = await rawRequest(
        h2.entryUri.port,
        path: h2.entryUri.path,
        host: '127.0.0.1:${h2.entryUri.port}',
      );
      expect(resp.status, 200);
      expect(views().length, 1);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'a later open closes the earlier one even when awaited',
    () async {
      final h1 = await PreviewSession.open(await zipIn('a.zip'), root: root);
      handles.add(h1);
      final p1 = h1.entryUri.port;
      final h2 = await PreviewSession.open(await zipIn('b.zip'), root: root);
      handles.add(h2);
      expect(await refused(p1), isTrue);
      final resp = await rawRequest(
        h2.entryUri.port,
        path: h2.entryUri.path,
        host: '127.0.0.1:${h2.entryUri.port}',
      );
      expect(resp.status, 200);
      expect(views().length, 1);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'sweep deletes the whole view folder',
    () async {
      final viewDir = Directory('${tmp.path}/admin_files/view/0123456789abcdef0123456789abcdef');
      await viewDir.create(recursive: true);
      await File('${viewDir.path}/index.html').writeAsString('test');
      await PreviewSession.sweep(root: root);
      expect(
        Directory('${tmp.path}/admin_files/view').existsSync(),
        false,
      );
      final inDir = Directory('${tmp.path}/admin_files/in');
      await File('${inDir.path}/dummy.txt').writeAsString('keep');
      await PreviewSession.sweep(root: root);
      expect(File('${inDir.path}/dummy.txt').existsSync(), true);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'sweep with no view folder does not throw',
    () async {
      await PreviewSession.sweep(root: root);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
