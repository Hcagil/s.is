import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

void main() {
  group('adminFileCsize', () {
    test('size 0', () {
      expect(adminFileCsize(0), 16);
    });
    test('size 1', () {
      expect(adminFileCsize(1), 17);
    });
    test('size 65535', () {
      expect(adminFileCsize(65535), 65551);
    });
    test('size 65536', () {
      expect(adminFileCsize(65536), 65552);
    });
    test('size 65537', () {
      expect(adminFileCsize(65537), 65569);
    });
    test('size 131072', () {
      expect(adminFileCsize(131072), 131104);
    });
    test('max bytes', () {
      final expected = adminFileMaxBytes + 16 * 400;
      expect(adminFileCsize(adminFileMaxBytes), expected);
    });
  });

  group('constants and enums', () {
    test('constants values', () {
      expect(adminFileMaxBytes, 26214400);
      expect(adminFileChunk, 65536);
      expect(adminFileTag, 16);
      expect(adminFileLife, const Duration(days: 7));
      expect(adminFileSkew, const Duration(minutes: 5));
    });

    test('AdminFileDir values', () {
      expect(AdminFileDir.up.wire, 'up');
      expect(AdminFileDir.up.aad, 1);
      expect(AdminFileDir.down.wire, 'down');
      expect(AdminFileDir.down.aad, 2);
    });
  });

  group('adminFileExpiry', () {
    final now = DateTime.utc(2026, 12, 17, 12);
    final nowS = now.millisecondsSinceEpoch ~/ 1000;

    test('exp == now is expired', () {
      expect(adminFileExpiry(nowS, now), AdminFileExp.expired);
    });
    test('exp == now - 1 is expired', () {
      expect(adminFileExpiry(nowS - 1, now), AdminFileExp.expired);
    });
    test('exp == now + 1 is ok', () {
      expect(adminFileExpiry(nowS + 1, now), AdminFileExp.ok);
    });
    test('exp == now + 7d + 5min is ok', () {
      final exp = nowS + 7 * 86400 + 300;
      expect(adminFileExpiry(exp, now), AdminFileExp.ok);
    });
    test('exp == now + 7d + 5min + 1s is tooFar', () {
      final exp = nowS + 7 * 86400 + 301;
      expect(adminFileExpiry(exp, now), AdminFileExp.tooFar);
    });
    test('huge exp is tooFar', () {
      expect(adminFileExpiry(9007199254740991, now), AdminFileExp.tooFar);
    });
    test('exp == 0 is expired', () {
      expect(adminFileExpiry(0, now), AdminFileExp.expired);
    });
  });

  group('adminFileUuidOk', () {
    const valid = '12345678-1234-1234-1234-123456789abc';
    test('valid uuid', () {
      expect(adminFileUuidOk(valid), isTrue);
    });
    test('uppercase letter', () {
      expect(adminFileUuidOk('12345678-1234-1234-1234-123456789ABC'), isFalse);
    });
    test('missing dashes', () {
      expect(adminFileUuidOk('12345678123412341234123456789abc'), isFalse);
    });
    test('empty', () {
      expect(adminFileUuidOk(''), isFalse);
    });
    test('35 chars', () {
      expect(adminFileUuidOk('12345678-1234-1234-1234-123456789ab'), isFalse);
    });
    test('37 chars', () {
      expect(adminFileUuidOk('12345678-1234-1234-1234-123456789abcd'), isFalse);
    });
    test('non-hex', () {
      expect(adminFileUuidOk('12345678-1234-1234-1234-123456789abg'), isFalse);
    });
  });

  group('adminFilePathOk', () {
    const ownUid = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
    const bridgeUid = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
    const hex = '0123456789abcdef0123456789abcdef';
    test('path under the given uid is ok', () {
      expect(adminFilePathOk('$bridgeUid/$hex', bridgeUid), isTrue);
    });
    test('path under another uid is refused', () {
      expect(adminFilePathOk('$ownUid/$hex', bridgeUid), isFalse);
    });
    test('path under another uid is refused', () {
      expect(adminFilePathOk('$bridgeUid/$hex', ownUid), isFalse);
    });
    test('hex 31 chars', () {
      expect(
        adminFilePathOk('$bridgeUid/${hex.substring(0, 31)}', bridgeUid),
        isFalse,
      );
    });
    test('hex 33 chars', () {
      expect(adminFilePathOk('$bridgeUid/${hex}0', bridgeUid), isFalse);
    });
    test('hex uppercase', () {
      expect(
        adminFilePathOk('$bridgeUid/${hex.toUpperCase()}', bridgeUid),
        isFalse,
      );
    });
    test('extra segment', () {
      expect(adminFilePathOk('$bridgeUid/$hex/x', bridgeUid), isFalse);
    });
    test('relative path', () {
      expect(adminFilePathOk('../$hex', bridgeUid), isFalse);
    });
    test('leading slash', () {
      expect(adminFilePathOk('/$bridgeUid/$hex', bridgeUid), isFalse);
    });
    test('empty', () {
      expect(adminFilePathOk('', bridgeUid), isFalse);
    });
  });

  group('adminFileDisplayName', () {
    test('remove separators', () {
      expect(adminFileDisplayName('a/b\\c.txt'), 'abc.txt');
    });
    test('remove control chars', () {
      expect(adminFileDisplayName('\u0000x\u0007y'), 'xy');
    });
    test('remove direction marks', () {
      expect(adminFileDisplayName('\u202Ename.txt'), 'name.txt');
      expect(adminFileDisplayName('ok‏name'), 'okname');
    });
    test('trim to 255 bytes', () {
      final long = 'a' * 300;
      final result = adminFileDisplayName(long);
      expect(utf8.encode(result).length, lessThanOrEqualTo(255));
      expect(result.length, lessThanOrEqualTo(255));
    });
    test('emoji not split', () {
      final name = 'a' * 254 + '😀';
      final result = adminFileDisplayName(name);
      final bytes = utf8.encode(result);
      expect(bytes.length, lessThanOrEqualTo(255));
      expect(result.runes.last, 97); // 'a'
      expect(result.contains('😀'), isFalse);
    });
    test('unchanged normal name', () {
      expect(adminFileDisplayName('photo.jpg'), 'photo.jpg');
    });
  });

  group('adminFileExtension', () {
    test('PDF', () {
      expect(adminFileExtension('a.PDF'), '.pdf');
    });
    test('hidden file', () {
      expect(adminFileExtension('.hidden'), '');
    });
    test('tar.gz', () {
      expect(adminFileExtension('x.tar.gz'), '.gz');
    });
    test('space in name', () {
      expect(adminFileExtension('a.b c'), '');
    });
    test('no extension', () {
      expect(adminFileExtension('noext'), '');
    });
  });
}
