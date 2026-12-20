import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/api/admin_view_crypto.dart' as crypto;
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_note_peek_entry.dart';

const nowSec = 1800000000;

late crypto.AdminViewKeyPair comp;
late crypto.AdminViewKeyPair phone;
late crypto.AdminViewKeyPair third;

AdminKeys keys({int pinnedEpoch = 1, int downEpoch = 1, bool pin = true}) {
  return AdminKeys(
    secret: phone.secret,
    public: phone.public,
    pinned: pin ? comp.public : null,
    published: true,
    pinnedEpoch: pinnedEpoch,
    upEpoch: 1,
    upSeq: 0,
    downEpoch: downEpoch,
    downSeq: 0,
  );
}

String seal(
  String plain, {
  int epoch = 1,
  int n = 5,
  int dir = 2,
  crypto.AdminViewKeyPair? from,
}) {
  final plaintext = utf8.encode(plain);
  final sealed = crypto.adminViewSeal(
    mySecret: (from ?? comp).secret,
    peerPublic: phone.public,
    dir: dir,
    epoch: epoch,
    seq: BigInt.from(n),
    plaintext: plaintext,
  );
  return base64.encode(sealed);
}

String note({
  int t = nowSec,
  String k = 'status',
  String l = 'hello line',
  String c = 'c-12',
}) {
  return jsonEncode({'v': 1, 'k': k, 't': t, 'l': l, 'c': c});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await RustLib.init();
    comp = crypto.adminViewGenerateKeypair();
    phone = crypto.adminViewGenerateKeypair();
    third = crypto.adminViewGenerateKeypair();
  });

  test('1. opens a sealed note', () {
    final r = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: seal(note()),
      nowSec: nowSec,
    );
    expect(r.line, equals('hello line'));
    expect(r.kind, equals('status'));
    expect(r.conv, equals('c-12'));
    expect(r.reason, isNull);
  });

  test('2. no keys', () {
    final r = openAdminNote(
      keys: null,
      epoch: 1,
      n: 5,
      ct: seal(note()),
      nowSec: nowSec,
    );
    expect(r.reason, equals('no_keys'));
    expect(r.line, isNull);
    expect(r.kind, isNull);
    expect(r.conv, isNull);
  });

  test('3. not pinned', () {
    final r = openAdminNote(
      keys: keys(pin: false),
      epoch: 1,
      n: 5,
      ct: seal(note()),
      nowSec: nowSec,
    );
    expect(r.reason, equals('not_pinned'));
    expect(r.line, isNull);
    expect(r.kind, isNull);
    expect(r.conv, isNull);
  });

  test('4. no ct', () {
    final r1 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: null,
      nowSec: nowSec,
    );
    expect(r1.reason, equals('no_ct'));
    expect(r1.line, isNull);
    expect(r1.kind, isNull);
    expect(r1.conv, isNull);

    final r2 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: '',
      nowSec: nowSec,
    );
    expect(r2.reason, equals('no_ct'));
    expect(r2.line, isNull);
    expect(r2.kind, isNull);
    expect(r2.conv, isNull);
  });

  test('5. old epoch', () {
    final r1 = openAdminNote(
      keys: keys(pinnedEpoch: 2, downEpoch: 1),
      epoch: 1,
      n: 5,
      ct: seal(note(), epoch: 1),
      nowSec: nowSec,
    );
    expect(r1.reason, equals('old_epoch'));
    expect(r1.line, isNull);
    expect(r1.kind, isNull);
    expect(r1.conv, isNull);

    final r2 = openAdminNote(
      keys: keys(pinnedEpoch: 1, downEpoch: 3),
      epoch: 2,
      n: 5,
      ct: seal(note(), epoch: 2),
      nowSec: nowSec,
    );
    expect(r2.reason, equals('old_epoch'));
    expect(r2.line, isNull);
    expect(r2.kind, isNull);
    expect(r2.conv, isNull);

    final r3 = openAdminNote(
      keys: keys(pinnedEpoch: 2, downEpoch: 1),
      epoch: 2,
      n: 5,
      ct: seal(note(), epoch: 2),
      nowSec: nowSec,
    );
    expect(r3.line, isNotNull);
    expect(r3.kind, equals('status'));
    expect(r3.conv, equals('c-12'));
    expect(r3.reason, isNull);
  });

  test('6. bad ct', () {
    final r = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: '!!not base64!!',
      nowSec: nowSec,
    );
    expect(r.reason, equals('bad_ct'));
    expect(r.line, isNull);
    expect(r.kind, isNull);
    expect(r.conv, isNull);
  });

  test('7. no open', () {
    final r1 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 6,
      ct: seal(note()),
      nowSec: nowSec,
    );
    expect(r1.reason, equals('no_open'));
    expect(r1.line, isNull);
    expect(r1.kind, isNull);
    expect(r1.conv, isNull);

    final r2 = openAdminNote(
      keys: keys(),
      epoch: 2,
      n: 5,
      ct: seal(note(), epoch: 1),
      nowSec: nowSec,
    );
    expect(r2.reason, equals('no_open'));
    expect(r2.line, isNull);
    expect(r2.kind, isNull);
    expect(r2.conv, isNull);

    final ct3 = seal(note(), epoch: 1, n: 5, from: third);
    final r3 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: ct3,
      nowSec: nowSec,
    );
    expect(r3.reason, equals('no_open'));
    expect(r3.line, isNull);
    expect(r3.kind, isNull);
    expect(r3.conv, isNull);

    final ct4 = seal(note(), epoch: 1, n: 5, dir: 0);
    final r4 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: ct4,
      nowSec: nowSec,
    );
    expect(r4.reason, equals('no_open'));
    expect(r4.line, isNull);
    expect(r4.kind, isNull);
    expect(r4.conv, isNull);
  });

  test('8. bad json', () {
    final ct = seal('not json');
    final r = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: ct,
      nowSec: nowSec,
    );
    expect(r.reason, equals('bad_json'));
    expect(r.line, isNull);
    expect(r.kind, isNull);
    expect(r.conv, isNull);
  });

  test('9. unknown kind', () {
    final ct = seal(note(k: 'chat'));
    final r = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: ct,
      nowSec: nowSec,
    );
    expect(r.reason, equals('unknown_kind'));
    expect(r.line, isNull);
    expect(r.kind, isNull);
    expect(r.conv, isNull);
  });

  test('10. time bounds', () {
    final r1 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: seal(note(t: nowSec - 86400)),
      nowSec: nowSec,
    );
    expect(r1.line, isNotNull);
    expect(r1.kind, equals('status'));
    expect(r1.conv, equals('c-12'));
    expect(r1.reason, isNull);

    final r2 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: seal(note(t: nowSec - 86401)),
      nowSec: nowSec,
    );
    expect(r2.reason, equals('bad_time'));
    expect(r2.line, isNull);
    expect(r2.kind, isNull);
    expect(r2.conv, isNull);

    final r3 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: seal(note(t: nowSec + 600)),
      nowSec: nowSec,
    );
    expect(r3.line, isNotNull);
    expect(r3.kind, equals('status'));
    expect(r3.conv, equals('c-12'));
    expect(r3.reason, isNull);

    final r4 = openAdminNote(
      keys: keys(),
      epoch: 1,
      n: 5,
      ct: seal(note(t: nowSec + 601)),
      nowSec: nowSec,
    );
    expect(r4.reason, equals('bad_time'));
    expect(r4.line, isNull);
    expect(r4.kind, isNull);
    expect(r4.conv, isNull);
  });
}
