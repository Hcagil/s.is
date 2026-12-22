import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_endpoint.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/switching_admin_file_transfer.dart';

import '../application/admin_file_fakes.dart';
import '../../../support/admin_transfer_rig.dart'
    show FakeRustApi, FakeSupabase;

/// Runs timers 100× faster than normal.
T fastTimers<T>(T Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(
    createTimer: (self, parent, zone, duration, callback) =>
        parent.createTimer(zone, duration ~/ 100, callback),
    createPeriodicTimer: (self, parent, zone, duration, callback) =>
        parent.createPeriodicTimer(zone, duration ~/ 100, callback),
  ),
);

class RecCloud implements AdminFileTransfer {
  Result<AdminFilePointer>? uploadResult;
  Result<String> receiveResult = const Ok('/cloud/in.bin');
  final List<
    ({String srcPath, String name, String mime, String? conv, String? text})
  >
  uploads = [];
  final List<({AdminFilePointer p, String? bridgeUid})> receives = [];

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    uploads.add((
      srcPath: srcPath,
      name: name,
      mime: mime,
      conv: conv,
      text: text,
    ));
    return uploadResult ?? const Err(NetworkFailure('cloud'));
  }

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    receives.add((p: p, bridgeUid: bridgeUid));
    return receiveResult;
  }

  @override
  Future<void> deleteObject(String path) async {}

  @override
  Future<void> deleteFile(String path) async {}

  @override
  Future<Result<String>> keepSent(String srcPath) async => const Ok('/tmp');

  @override
  Future<void> wipe() async {}
}

class Rail implements AdminDirectRail {
  @override
  final AdminRail rail;
  @override
  final SupabaseClient? client;
  @override
  final AdminEndpoint? endpoint;

  Rail(this.rail, {this.client, this.endpoint});

  @override
  AdminPanelsRepository? get repo => null;

  @override
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  }) async => rail;

  @override
  Future<bool> savedRailDiffers(AdminRail rail) async => false;

  @override
  Future<void> reset() async {}

  @override
  Future<void> drop() async {}
}

AdminEndpoint ep(String url, String token) => AdminEndpoint(
  url: url,
  token: token,
  exp: 4000000000,
  issued: 1800000000,
  epoch: 1,
);

void main() {
  late HttpServer server;
  late int hits;
  late Directory tmp;
  late Future<void> Function(HttpRequest) answer;
  late RecCloud cloud;

  SwitchingAdminFileTransfer make() {
    final e = ep('http://127.0.0.1:${server.port}', 'door-tok');
    return SwitchingAdminFileTransfer(
      cloud,
      Rail(AdminRail.direct, client: buildTunnelClient(e), endpoint: e),
      FakeSupabase([]),
    );
  }

  Future<Result<String>> receive(SwitchingAdminFileTransfer x) => x.receive(
    testPointer(
      exp: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 86400,
      csize: adminFileCsize(100),
    ),
    bridgeUid: '11111111-2222-4333-8444-555555555555',
  );

  const limit = Duration(milliseconds: 1500);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    RustLib.initMock(api: FakeRustApi()..plainSize = 100);
    tmp = Directory.systemTemp.createTempSync('silent');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmp.path,
        );
    hits = 0;
    cloud = RecCloud();
    answer = (r) => Completer<void>().future;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      hits++;
      unawaited(r.drain<void>().catchError((_) {}));
      await answer(r);
    });
  });

  tearDown(() async {
    await server.close(force: true);
    RustLib.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test(
    'a direct upload that never gets an answer ends and the cloud takes over',
    () async {
      final x = make();
      final f = File('${tmp.path}/src.bin')
        ..writeAsBytesSync(List<int>.generate(100, (i) => i));
      final r = fastTimers(
        () => x.upload(
          srcPath: f.path,
          name: 'src.bin',
          mime: 'application/octet-stream',
        ),
      );
      await r.timeout(
        limit,
        onTimeout: () => fail('the direct upload did not end; hits $hits'),
      );
      expect(hits, greaterThan(0), reason: 'the direct road was tried');
      expect(cloud.uploads, hasLength(1));
    },
  );

  test(
    'a direct download that never gets an answer ends and the cloud takes over',
    () async {
      final x = make();
      final r = await fastTimers(() => receive(x)).timeout(
        limit,
        onTimeout: () => fail('the direct download did not end; hits $hits'),
      );
      expect(hits, greaterThan(0), reason: 'the direct road was tried');
      expect(cloud.receives, hasLength(1));
      expect(r, isA<Ok<String>>());
      expect((r as Ok<String>).value, '/cloud/in.bin');
    },
  );

  test(
    'a direct download that stops half way ends and the cloud takes over',
    () async {
      answer = (r) async {
        r.response.bufferOutput = false;
        r.response.contentLength = adminFileCsize(100);
        r.response.add(List<int>.filled(10, 7));
        await r.response.flush();
        await Completer<void>().future;
      };
      final x = make();
      final r = await fastTimers(() => receive(x)).timeout(
        limit,
        onTimeout: () => fail('the direct download did not end; hits $hits'),
      );
      expect(hits, greaterThan(0), reason: 'the direct road was tried');
      expect(cloud.receives, hasLength(1));
      expect(r, isA<Ok<String>>());
      expect((r as Ok<String>).value, '/cloud/in.bin');
    },
  );

  test('guard: a slow but moving download is not cut', () async {
    final size = adminFileCsize(100);
    answer = (r) async {
      r.response.bufferOutput = false;
      r.response.contentLength = size;
      for (var sent = 0; sent < size;) {
        final n = size - sent < size ~/ 20 + 1 ? size - sent : size ~/ 20 + 1;
        r.response.add(List<int>.filled(n, 7));
        await r.response.flush();
        sent += n;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await r.response.close();
    };
    final x = make();
    final r = await fastTimers(() => receive(x))
        .timeout(const Duration(seconds: 20));
    expect(cloud.receives, isEmpty, reason: 'the direct download finished');
    expect(r, isA<Ok<String>>());
  });
}
