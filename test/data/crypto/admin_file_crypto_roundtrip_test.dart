import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/api/admin_file_crypto.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

List<int> _hexDecode(String hex) {
  final bytes = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return bytes;
}

List<int> _plaintext(int n) => List.generate(n, (i) => (i * 7 + 3) % 256);

void main() {
  late Directory tempDir;
  setUpAll(() async {
    await RustLib.init();
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync();
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  group('vector', () {
    final vectorJson = File('rust/testdata/admin_files_vector.json')
        .readAsStringSync();
    final vector = jsonDecode(vectorJson) as Map<String, dynamic>;
    final keyHex = vector['key_hex'] as String;
    final key = _hexDecode(keyHex);
    final cases = vector['cases'] as List<dynamic>;

    for (final caseMap in cases) {
      final caseData = caseMap as Map<String, dynamic>;
      final dirStr = caseData['dir'] as String;
      final dir = dirStr == 'up' ? 1 : 2;
      final n = caseData['n'] as int;
      final csize = BigInt.from(caseData['csize'] as int);
      final digest = caseData['digest'] as String;
      final ctHex = caseData['ct_hex'] as String?;
      final ctBytes = ctHex == null ? null : _hexDecode(ctHex);

      test('encrypt $n bytes dir $dirStr', () async {
        final src = File('${tempDir.path}/src.bin');
        final dst = File('${tempDir.path}/dst.bin');
        src.writeAsBytesSync(_plaintext(n));

        final sealed = await adminFileEncrypt(
          srcPath: src.path,
          dstPath: dst.path,
          key: key,
          dir: dir,
        );

        expect(sealed.csize, equals(csize));
        expect(sealed.digest, equals(digest));
        if (ctBytes != null) expect(dst.readAsBytesSync(), equals(ctBytes));
      });

      test('decrypt $n bytes dir $dirStr', () async {
        final src = File('${tempDir.path}/src.bin');
        final dst = File('${tempDir.path}/dst.bin');
        if (ctBytes != null) {
          src.writeAsBytesSync(ctBytes);
        } else {
          // large cases ship only csize+digest: seal first (pinned above)
          final plain = File('${tempDir.path}/plain.bin')
            ..writeAsBytesSync(_plaintext(n));
          await adminFileEncrypt(
            srcPath: plain.path,
            dstPath: src.path,
            key: key,
            dir: dir,
          );
        }

        final outSize = await adminFileDecrypt(
          srcPath: src.path,
          dstPath: dst.path,
          key: key,
          dir: dir,
          csize: csize,
          digest: digest,
        );

        expect(outSize, equals(BigInt.from(n)));
        expect(dst.readAsBytesSync(), equals(_plaintext(n)));
      });
    }

    test('roundtrip n in [0,5,65537] dir 1', () async {
      for (final n in [0, 5, 65537]) {
        final src = File('${tempDir.path}/src_$n.bin');
        final enc = File('${tempDir.path}/enc_$n.bin');
        final dec = File('${tempDir.path}/dec_$n.bin');
        src.writeAsBytesSync(_plaintext(n));

        final sealed = await adminFileEncrypt(
          srcPath: src.path,
          dstPath: enc.path,
          key: key,
          dir: 1,
        );

        final outSize = await adminFileDecrypt(
          srcPath: enc.path,
          dstPath: dec.path,
          key: key,
          dir: 1,
          csize: sealed.csize,
          digest: sealed.digest,
        );

        expect(outSize, equals(BigInt.from(n)));
        expect(dec.readAsBytesSync(), equals(_plaintext(n)));
      }
    });

    test('negative: wrong dir', () async {
      final caseData = cases.first as Map<String, dynamic>;
      final dir = caseData['dir'] == 'up' ? 1 : 2;
      final wrongDir = dir == 1 ? 2 : 1;
      final ctHex = caseData['ct_hex'] as String;
      final ctBytes = _hexDecode(ctHex);
      final src = File('${tempDir.path}/src.bin');
      final dst = File('${tempDir.path}/dst.bin');
      src.writeAsBytesSync(ctBytes);

      expect(
        () => adminFileDecrypt(
          srcPath: src.path,
          dstPath: dst.path,
          key: key,
          dir: wrongDir,
          csize: BigInt.from(caseData['csize'] as int),
          digest: caseData['digest'] as String,
        ),
        throwsA(anything),
      );
    });

    test('negative: flipped byte', () async {
      final caseData = cases.first as Map<String, dynamic>;
      final ctHex = caseData['ct_hex'] as String;
      final ctBytes = _hexDecode(ctHex);
      final flipped = List<int>.from(ctBytes);
      if (flipped.isNotEmpty) flipped[0] ^= 0x01;
      final src = File('${tempDir.path}/src.bin');
      final dst = File('${tempDir.path}/dst.bin');
      src.writeAsBytesSync(flipped);

      expect(
        () => adminFileDecrypt(
          srcPath: src.path,
          dstPath: dst.path,
          key: key,
          dir: caseData['dir'] == 'up' ? 1 : 2,
          csize: BigInt.from(caseData['csize'] as int),
          digest: caseData['digest'] as String,
        ),
        throwsA(anything),
      );
    });

    test('negative: wrong digest', () async {
      final caseData = cases.first as Map<String, dynamic>;
      final ctHex = caseData['ct_hex'] as String;
      final ctBytes = _hexDecode(ctHex);
      final src = File('${tempDir.path}/src.bin');
      final dst = File('${tempDir.path}/dst.bin');
      src.writeAsBytesSync(ctBytes);

      expect(
        () => adminFileDecrypt(
          srcPath: src.path,
          dstPath: dst.path,
          key: key,
          dir: caseData['dir'] == 'up' ? 1 : 2,
          csize: BigInt.from(caseData['csize'] as int),
          digest: 'deadbeef',
        ),
        throwsA(anything),
      );
    });
  });
}
