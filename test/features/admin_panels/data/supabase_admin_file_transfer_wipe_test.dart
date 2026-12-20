import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

import '../../../support/admin_transfer_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Rig rig;
  late Directory cache;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    rig = Rig()..init();
    RustLib.initMock(api: rig.rust);
    cache = Directory.systemTemp.createTempSync('sis-cache');

    messenger.setMockMethodCallHandler(pathProvider, (call) async {
      if (call.method == 'getTemporaryDirectory') {
        return cache.path;
      }
      return null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(pathProvider, null);
    rig.dispose();
    RustLib.dispose();
    if (cache.existsSync()) {
      cache.deleteSync(recursive: true);
    }
  });

  test('W1: wipe deletes share_plus folder but keeps other files', () async {
    final sharePlusFile = File('${cache.path}/share_plus/abc/doc.pdf');
    sharePlusFile.createSync(recursive: true);
    final otherFile = File('${cache.path}/other/keep.txt');
    otherFile.createSync(recursive: true);

    await rig.transfer.wipe();

    expect(Directory('${cache.path}/share_plus').existsSync(), isFalse);
    expect(otherFile.existsSync(), isTrue);
  });

  test(
    'W2: wipe completes without throwing when share_plus folder absent',
    () async {
      await expectLater(rig.transfer.wipe(), completes);
    },
  );

  test('W3: wipe deletes admin files folder', () async {
    final adminFile = File('${rig.tmp.path}/admin_files/in/x.bin');
    adminFile.createSync(recursive: true);

    await rig.transfer.wipe();

    expect(adminFile.existsSync(), isFalse);
  });
}
