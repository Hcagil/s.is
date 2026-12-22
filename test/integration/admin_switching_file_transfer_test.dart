@Tags(['integration'])
library;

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

import '../features/admin_panels/application/admin_file_fakes.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';

SupabaseClient _plain() => SupabaseClient(
  _url,
  _key,
  authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
);

Future<SupabaseClient> _signedIn(String email) async {
  final c = _plain();
  await c.auth.signInWithPassword(email: email, password: _pw);
  expect(await c.rpc('activate_session'), isTrue);
  return c;
}

AdminEndpoint ep(String url, String token) => AdminEndpoint(
  url: url,
  token: token,
  exp: 4000000000,
  issued: 1800000000,
  epoch: 1,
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
    return uploadResult ?? const Err(NetworkFailure('x'));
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

late SupabaseClient owner;
late SupabaseClient bridge;
late Directory tmp;
late HttpServer door;
late List<String> doorHits;

String doorUrl() => 'http://127.0.0.1:${door.port}';

Future<File> src() async {
  final f = File(
    '${tmp.path}/src-${DateTime.now().microsecondsSinceEpoch}.bin',
  );
  await f.writeAsBytes(List<int>.generate(100, (i) => i));
  return f;
}

Future<Result<AdminFilePointer>> upload(
  SwitchingAdminFileTransfer x,
  File f,
) async {
  return await x.upload(
    srcPath: f.path,
    name: 'src.bin',
    mime: 'application/octet-stream',
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    await RustLib.init();
    owner = await _signedIn('avowner@sis.test');
    bridge = await _signedIn('avbridge@sis.test');
    tmp = Directory.systemTemp.createTempSync('sw-xfer');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmp.path,
        );
    doorHits = [];
    door = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    door.listen((r) async {
      doorHits.add('${r.method} ${r.uri.path}');
      await r.drain<void>();
      r.response.statusCode = 500;
      await r.response.close();
    });
  });

  setUp(() => doorHits.clear());

  tearDownAll(() async {
    await owner.dispose();
    await bridge.dispose();
    await door.close(force: true);
    await tmp.delete(recursive: true);
  });

  test(
    'direct rail: upload lands in the main user folder over the tunnel',
    () async {
      final cloud = RecCloud();
      final tunnelClient = buildTunnelClient(
        ep(_url, owner.auth.currentSession!.accessToken),
      );
      final x = SwitchingAdminFileTransfer(
        cloud,
        Rail(
          AdminRail.direct,
          client: tunnelClient,
          endpoint: ep(_url, owner.auth.currentSession!.accessToken),
        ),
        owner,
      );
      final f = await src();
      final r = await upload(x, f);
      expect(r, isA<Ok<AdminFilePointer>>());
      final p = (r as Ok<AdminFilePointer>).value;
      addTearDown(() async {
        await owner.storage.from('admin-files').remove([p.path]);
      });
      expect(
        p.path,
        matches(RegExp('^${owner.auth.currentUser!.id}/[0-9a-f]{32}\$')),
      );
      expect(cloud.uploads, isEmpty);
      final got = await bridge.storage.from('admin-files').download(p.path);
      expect(got.length, p.csize);
    },
  );

  test(
    'direct rail, no signed-in main user: falls back to the cloud once',
    () async {
      final cloud = RecCloud()
        ..uploadResult = Ok(testPointer(dir: AdminFileDir.up));
      final x = SwitchingAdminFileTransfer(
        cloud,
        Rail(
          AdminRail.direct,
          client: buildTunnelClient(ep(doorUrl(), 'door-tok-1')),
          endpoint: ep(doorUrl(), 'door-tok-1'),
        ),
        _plain(),
      );
      final f = await src();
      final r = await upload(x, f);
      expect(r, isA<Ok<AdminFilePointer>>());
      expect(cloud.uploads.length, 1);
      expect(doorHits, isEmpty);
    },
  );

  test(
    'direct rail, direct upload fails: cloud once, its result returned',
    () async {
      final want = testPointer(dir: AdminFileDir.up);
      final cloud = RecCloud()..uploadResult = Ok(want);
      final x = SwitchingAdminFileTransfer(
        cloud,
        Rail(
          AdminRail.direct,
          client: buildTunnelClient(ep(doorUrl(), 'door-tok-3')),
          endpoint: ep(doorUrl(), 'door-tok-3'),
        ),
        owner,
      );
      final r = await upload(x, await src());
      expect(r, isA<Ok<AdminFilePointer>>());
      expect((r as Ok<AdminFilePointer>).value.path, want.path);
      expect(cloud.uploads.length, 1);
      expect(doorHits, isNotEmpty);
    },
  );

  test('direct rail, direct and cloud both fail: the cloud failure', () async {
    final cloud = RecCloud();
    final x = SwitchingAdminFileTransfer(
      cloud,
      Rail(
        AdminRail.direct,
        client: buildTunnelClient(ep(doorUrl(), 'door-tok-3')),
        endpoint: ep(doorUrl(), 'door-tok-3'),
      ),
      owner,
    );
    final r = await upload(x, await src());
    expect(r, isA<Err<AdminFilePointer>>());
    expect((r as Err<AdminFilePointer>).failure, isA<NetworkFailure>());
    expect(cloud.uploads.length, 1);
    expect(doorHits, isNotEmpty);
  });

  test('direct rail with no direct client: cloud only', () async {
    final want = testPointer(dir: AdminFileDir.up);
    final cloud = RecCloud()..uploadResult = Ok(want);
    final x = SwitchingAdminFileTransfer(cloud, Rail(AdminRail.direct), owner);
    final r = await upload(x, await src());
    expect(r, isA<Ok<AdminFilePointer>>());
    expect(cloud.uploads.length, 1);
    expect(doorHits, isEmpty);
  });

  test('cloud rail: upload goes to the cloud', () async {
    final cloud = RecCloud()
      ..uploadResult = Ok(testPointer(dir: AdminFileDir.up));
    final x = SwitchingAdminFileTransfer(cloud, Rail(AdminRail.cloud), owner);
    final f = await src();
    final r = await upload(x, f);
    expect(r, isA<Ok<AdminFilePointer>>());
    expect(cloud.uploads.length, 1);
    expect(doorHits, isEmpty);
  });

  test(
    'direct rail: receive tries the tunnel, then falls back to the cloud',
    () async {
      final cloud = RecCloud();
      final x = SwitchingAdminFileTransfer(
        cloud,
        Rail(
          AdminRail.direct,
          client: buildTunnelClient(ep(doorUrl(), 'door-tok-2')),
          endpoint: ep(doorUrl(), 'door-tok-2'),
        ),
        owner,
      );
      final r = await x.receive(
        testPointer(
          exp: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 86400,
          csize: adminFileCsize(100),
        ), // valid now
        bridgeUid: '11111111-2222-4333-8444-555555555555',
      );
      expect(doorHits, isNotEmpty);
      expect(cloud.receives.length, 1);
      expect(r, isA<Ok<String>>());
      expect((r as Ok<String>).value, '/cloud/in.bin');
    },
  );

  test('cloud rail: receive goes to the cloud only', () async {
    final cloud = RecCloud();
    final x = SwitchingAdminFileTransfer(cloud, Rail(AdminRail.cloud), owner);
    final r = await x.receive(
      testPointer(exp: 4000000000),
      bridgeUid: '11111111-2222-4333-8444-555555555555',
    );
    expect(cloud.receives.length, 1);
    expect(doorHits, isEmpty);
    expect(r, isA<Ok<String>>());
    expect((r as Ok<String>).value, '/cloud/in.bin');
  });
}
