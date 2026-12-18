import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

void main() {
  const bridge = '11111111-2222-4333-8444-555555555555';
  const own = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
  const hex = '0123456789abcdef0123456789abcdef';

  test('TRUE: valid path with bridgeUid and ownUid', () {
    expect(
      adminDownPathOk('$bridge/$hex', bridgeUid: bridge, ownUid: own),
      isTrue,
    );
  });

  test('TRUE: valid path with bridgeUid and no ownUid', () {
    expect(adminDownPathOk('$bridge/$hex', bridgeUid: bridge), isTrue);
  });

  test('FALSE: bridgeUid is null', () {
    expect(
      adminDownPathOk('$bridge/$hex', bridgeUid: null, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: bridgeUid is null with a path that looks fine', () {
    expect(adminDownPathOk('$bridge/$hex', bridgeUid: null), isFalse);
  });

  test('FALSE: path under another uuid', () {
    expect(
      adminDownPathOk('$own/$hex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: bridgeUid uppercase in both path and arg', () {
    final upperBridge = own.toUpperCase();
    expect(
      adminDownPathOk('$upperBridge/$hex', bridgeUid: upperBridge),
      isFalse,
    );
  });

  test('FALSE: bridgeUid not a uuid', () {
    const notUuid = 'not-a-uuid';
    expect(
      adminDownPathOk('$notUuid/$hex', bridgeUid: notUuid, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: bridgeUid equals ownUid', () {
    expect(
      adminDownPathOk('$bridge/$hex', bridgeUid: bridge, ownUid: bridge),
      isFalse,
    );
  });

  test('FALSE: hex 31 chars', () {
    final shortHex = hex.substring(0, 31);
    expect(
      adminDownPathOk('$bridge/$shortHex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: hex 33 chars', () {
    final longHex = '${hex}0';
    expect(
      adminDownPathOk('$bridge/$longHex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: hex uppercase', () {
    final upperHex = hex.toUpperCase();
    expect(
      adminDownPathOk('$bridge/$upperHex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: hex with a non-hex char', () {
    final badHex = '${hex.substring(0, 31)}g';
    expect(
      adminDownPathOk('$bridge/$badHex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: empty hex', () {
    expect(
      adminDownPathOk('$bridge/', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: extra segment', () {
    expect(
      adminDownPathOk('$bridge/$hex/x', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: leading slash', () {
    expect(
      adminDownPathOk('/$bridge/$hex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: trailing slash', () {
    expect(
      adminDownPathOk('$bridge/$hex/', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: trailing newline', () {
    expect(
      adminDownPathOk('$bridge/$hex\n', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: no slash', () {
    expect(
      adminDownPathOk('$bridge$hex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: empty path', () {
    expect(adminDownPathOk('', bridgeUid: bridge, ownUid: own), isFalse);
  });

  test('FALSE: path traversal', () {
    expect(
      adminDownPathOk('$bridge/../$hex', bridgeUid: bridge, ownUid: own),
      isFalse,
    );
  });

  test('FALSE: bridgeUid empty string', () {
    expect(
      adminDownPathOk('$bridge/$hex', bridgeUid: '', ownUid: own),
      isFalse,
    );
  });
}
