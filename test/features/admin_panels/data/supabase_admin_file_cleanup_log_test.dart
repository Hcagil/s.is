@Tags(['vmservice'])
library;

import 'dart:developer';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

import '../../../support/admin_transfer_rig.dart';

// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

class _LockingRust extends FakeRustApi {
  String? lockedDir;

  @override
  Future<BigInt> crateApiAdminFileCryptoAdminFileDecrypt({
    required String srcPath,
    required String dstPath,
    required List<int> key,
    required int dir,
    required BigInt csize,
    required String digest,
  }) async {
    await File(dstPath).writeAsBytes([1, 2, 3]);
    lockedDir = File(dstPath).parent.path;
    await Process.run('chmod', ['555', lockedDir!]);
    throw Exception('boom');
  }
}

Future<void> c1Body(Rig rig) async {
  final locking = _LockingRust()
    ..inDir = rig.inDir
    ..plainSize = 100;
  RustLib.dispose();
  RustLib.initMock(api: locking);
  final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
  await Future<void>.delayed(const Duration(milliseconds: 300));
  try {
    if (locking.lockedDir != null) {
      await Process.run('chmod', ['755', locking.lockedDir!]);
    }
    expect(locking.lockedDir, isNotNull);
    expect(r, isA<Err<String>>());
  } finally {
    if (locking.lockedDir != null) {
      await Process.run('chmod', ['755', locking.lockedDir!]);
    }
  }
}

late VmService svc;
final records = <LogRecord>[];

List<LogRecord> cleanupLogs() => records
    .where(
      (r) => (r.message?.valueAsString ?? '').startsWith(
        'admin files cleanup failed',
      ),
    )
    .toList();

void main() {
  late Rig rig;

  setUpAll(() async {
    final uri = (await Service.getInfo()).serverWebSocketUri;
    if (uri == null) fail('run with flutter test --enable-vmservice');
    svc = await vmServiceConnectUri(uri.toString());
    svc.onLoggingEvent.listen((e) => records.add(e.logRecord!));
    await svc.streamListen(EventStreams.kLogging);
  });

  tearDownAll(() => svc.dispose());

  setUp(() {
    rig = Rig()..init();
    RustLib.initMock(api: rig.rust);
    records.clear();
  });

  tearDown(() {
    RustLib.dispose();
    rig.dispose();
  });

  test('C1 a failed cleanup delete logs its error type only', () async {
    await c1Body(rig);
    final logs = cleanupLogs();
    expect(logs, isNotEmpty);
    for (final log in logs) {
      expect(
        log.message!.valueAsString,
        'admin files cleanup failed: SessionStoreFailure',
      );
    }
    expect(
      records.any(
        (r) =>
            (r.message?.valueAsString ?? '').contains(rig.tmp.path) ||
            (r.message?.valueAsString ?? '').contains('f.bin'),
      ),
      isFalse,
    );
  });

  test('C2 control a working cleanup logs nothing', () async {
    rig.rust.mode = DecryptMode.throwAfterPartial;
    final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(r, isA<Err<String>>());
    expect(cleanupLogs(), isEmpty);
  });
}
