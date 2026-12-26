// test/features/admin_panels/application/admin_wipe_transfer_race_test.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/admin_panels/data/switching_admin_file_transfer.dart';
import 'package:sis/features/admin_panels/data/admin_endpoint.dart';
import 'package:flutter/services.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_transfer_rig.dart'
    show FakeRustApi, FakeSupabase;
import '../data/admin_silent_transfer_test.dart' show RecCloud, Rail, ep;
import 'admin_fakes.dart';
import 'admin_file_fakes.dart' show testPointer;

const me = Member(userId: 'u1', displayName: 'Maya');

class HeldClearStore extends FakeAdminSnapshotStore {
  final Completer<void> reached = Completer<void>();
  final Completer<void> hold = Completer<void>();

  @override
  Future<void> clear() async {
    if (!reached.isCompleted) reached.complete();
    await hold.future;
    await super.clear();
  }
}

Future<ProviderContainer> scope(
  SwitchingAdminFileTransfer x,
  HeldClearStore snap,
) async {
  _Session.initial = const Allowed(me);
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      adminPanelsRepositoryProvider.overrideWithValue(FakeAdminRepository()),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(snap),
      adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
      adminFileTransferProvider.overrideWithValue(x),
      adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
    ],
  );
  c.listen(adminOwnerWipeProvider, (_, _) {});
  c.listen(adminPanelsProvider, (_, _) {});
  c.listen(adminFilesProvider, (_, _) {});
  await c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  return c;
}

Future<void> untilHit() async {
  for (var i = 0; i < 200 && hits == 0; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(hits, 1, reason: 'setup: the direct road was tried');
}

List<String> left() => Directory('${tmp.path}/admin_files').existsSync()
    ? [
        for (final e in Directory(
          '${tmp.path}/admin_files',
        ).listSync(recursive: true))
          if (e is File) e.path,
      ]
    : [];

class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  void emit(SessionState s) => state = AsyncData(s);
}

late HttpServer server;
late int hits;
late Directory tmp;
late Future<void> Function(HttpRequest) answer;
late RecCloud cloud;
late Completer<int> verdict;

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

void main() {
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
    verdict = Completer<int>();
    answer = (r) async {
      final code = await verdict.future;
      if (code != 200) {
        r.response.statusCode = code;
        await r.response.close();
        return;
      }
      final size = adminFileCsize(100);
      r.response.contentLength = size;
      r.response.add(List<int>.filled(size, 7));
      await r.response.close();
    };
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

  test('a direct download that fails while the wipe is still clearing makes no cloud try and leaves no file', () async {
    final x = make();
    final snap = HeldClearStore();
    final c = await scope(x, snap);
    final r = receive(x);
    await untilHit();
    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await snap.reached.future.timeout(const Duration(seconds: 5));
    verdict.complete(500);
    expect(await r.timeout(const Duration(seconds: 5)), isA<Err<String>>());
    snap.hold.complete();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(cloud.receives, isEmpty);
    expect(left(), isEmpty);
  });

  test('a direct upload that fails while the wipe is still clearing makes no cloud try', () async {
    final x = make();
    final snap = HeldClearStore();
    final c = await scope(x, snap);
    final src = File('${tmp.path}/src.bin')
      ..writeAsBytesSync(List<int>.filled(100, 0));
    final r = x.upload(
      srcPath: src.path,
      name: 'src.bin',
      mime: 'application/octet-stream',
    );
    await untilHit();
    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await snap.reached.future.timeout(const Duration(seconds: 5));
    verdict.complete(500);
    expect(
      await r.timeout(const Duration(seconds: 5)),
      isA<Err<AdminFilePointer>>(),
    );
    snap.hold.complete();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(cloud.uploads, isEmpty);
    expect(left(), isEmpty);
  });

  test('after a wipe the next transfer uses the direct road again', () async {
    final x = make();
    await x.wipe();
    verdict.complete(200);
    final r = await receive(x).timeout(const Duration(seconds: 5));
    expect(hits, greaterThan(0), reason: 'the direct road was used');
    expect(r, isA<Ok<String>>());
    expect(cloud.receives, isEmpty);
  });

  test(
    '[m-2731] guard: without a wipe a failed download never takes the cloud',
    () async {
      final x = make();
      verdict.complete(500);
      final r = await receive(x).timeout(const Duration(seconds: 5));
      expect(cloud.receives, isEmpty);
      expect(r, isA<Err<String>>());
    },
  );
}
