import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_file_transfer.dart';

import '../../../support/admin_transfer_rig.dart';

class HoldRust extends FakeRustApi {
  final Completer<void> reached = Completer<void>();
  final Completer<void> hold = Completer<void>();

  @override
  Future<BigInt> crateApiAdminFileCryptoAdminFileDecrypt({
    required String srcPath,
    required String dstPath,
    required List<int> key,
    required int dir,
    required BigInt csize,
    required String digest,
  }) async {
    reached.complete();
    await hold.future;
    return super.crateApiAdminFileCryptoAdminFileDecrypt(
      srcPath: srcPath,
      dstPath: dstPath,
      key: key,
      dir: dir,
      csize: csize,
      digest: digest,
    );
  }
}

void main() {
  late Rig rig;
  final start = DateTime.now();

  setUp(() {
    rig = Rig()..init();
    rig.tmpDir.createSync(recursive: true);
  });

  tearDown(() => rig.dispose());

  File put(
    String name, {
    Duration age = const Duration(hours: 1),
    Directory? dir,
  }) {
    final targetDir = dir ?? rig.tmpDir;
    final file = File('${targetDir.path}/$name');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync([1, 2, 3]);
    file.setLastModifiedSync(start.subtract(age));
    return file;
  }

  Future<void> sweep() =>
      sweepAdminTmp(before: start, root: () async => rig.tmp);

  const hex = 'ab' * 16;

  test('old files of this module go', () async {
    final up = put('$hex.up');
    final dl = put('$hex.dl');
    final part = put('$hex.part');
    await sweep();
    expect(up.existsSync(), isFalse);
    expect(dl.existsSync(), isFalse);
    expect(part.existsSync(), isFalse);
  });

  test('a file changed after the app start stays, one from 2 seconds before it goes', () async {
    final later = put('$hex.up', age: const Duration(seconds: -5));
    final earlier = put('${'cd' * 16}.up', age: const Duration(seconds: 2));
    await sweep();
    expect(later.existsSync(), isTrue);
    expect(earlier.existsSync(), isFalse);
  });

  test('other names stay', () async {
    final names = [
      'notes.txt',
      hex,
      '$hex.txt',
      '$hex.up.bak',
      'x$hex.up',
      '${hex}a.up',
      '${'ab' * 15}.up',
      '${'zz' * 16}.up',
    ];
    final files = <File>[];
    for (final n in names) {
      files.add(put(n));
    }
    await sweep();
    for (final f in files) {
      expect(f.existsSync(), isTrue);
    }
  });

  test('a folder with such a name stays with its content', () async {
    final dir = Directory('${rig.tmpDir.path}/$hex.up');
    dir.createSync(recursive: true);
    final inner = File('${dir.path}/inner');
    inner.writeAsBytesSync([1, 2, 3]);
    inner.setLastModifiedSync(start.subtract(const Duration(hours: 1)));
    await sweep();
    expect(dir.existsSync(), isTrue);
    expect(inner.existsSync(), isTrue);
  });

  test('a link with such a name stays and its target stays', () async {
    final target = put('keep.bin', dir: rig.tmp);
    final link = Link('${rig.tmpDir.path}/$hex.dl');
    link.createSync(target.path);
    await sweep();
    expect(link.existsSync(), isTrue);
    expect(target.existsSync(), isTrue);
  });

  test('files in the other admin folders stay', () async {
    final dl = put('$hex.dl', dir: rig.inDir);
    final up = put('$hex.up', dir: Directory('${rig.tmp.path}/admin_files'));
    await sweep();
    expect(dl.existsSync(), isTrue);
    expect(up.existsSync(), isTrue);
  });

  test('no folder yet: nothing happens', () async {
    rig.tmpDir.deleteSync(recursive: true);
    await sweep();
    expect(rig.tmpDir.existsSync(), isFalse);
  });

  test('the file of a running transfer stays', () async {
    final rust = HoldRust()
      ..inDir = rig.inDir
      ..plainSize = 100;
    RustLib.initMock(api: rust);
    addTearDown(RustLib.dispose);

    final r = rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
    await rust.reached.future.timeout(const Duration(seconds: 5));
    final before = rig.files(rig.tmpDir);
    expect(before, isNotEmpty, reason: 'setup: the transfer has a temp file');
    await sweep();
    expect(rig.files(rig.tmpDir), unorderedEquals(before));
    rust.hold.complete();
    await r;
  });
}
