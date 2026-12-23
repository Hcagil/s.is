import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:sis/features/admin_panels/data/admin_endpoint.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

const int now = 1800000000;
const int defaultSeq = now - 5;
const int epoch = 7;

// Model keys
final List<int> phoneSecret = List<int>.filled(32, 1);
final List<int> phonePub = List<int>.filled(32, 2);
final List<int> compPub = List<int>.filled(32, 3);
final List<int> otherCompPub = List<int>.filled(32, 9);

final AdminKeys keys = AdminKeys(
  secret: phoneSecret,
  public: phonePub,
  pinned: compPub,
  published: true,
  pinnedEpoch: epoch,
);

String body({
  Object? v = 1,
  Object? k = 'endpoint',
  Object? u = 'https://door.example.test',
  Object? x = 'tok-test-1',
  Object? t = now + 3600,
}) {
  final map = <String, Object?>{};
  if (v != '#omit') map['v'] = v;
  if (k != '#omit') map['k'] = k;
  if (u != '#omit') map['u'] = u;
  if (x != '#omit') map['x'] = x;
  if (t != '#omit') map['t'] = t;
  return jsonEncode(map);
}

class _Sealed {
  final List<int> plaintext;
  final List<int> recipientSecret;
  final List<int> sealerPub;
  final int dir;
  final int epoch;
  final int seq;
  _Sealed({
    required this.plaintext,
    required this.recipientSecret,
    required this.sealerPub,
    required this.dir,
    required this.epoch,
    required this.seq,
  });
}

class FakeRustApi implements RustLibApi {
  final Map<int, _Sealed> _store = {};

  int _nextId = 1;

  List<int> seal(
    String plaintext, {
    List<int>? fromSecretOf,
    List<int>? toPublic,
    int dir = 2,
    int epoch = epoch,
    int seq = defaultSeq,
  }) {
    final id = _nextId++;
    _store[id] = _Sealed(
      plaintext: utf8.encode(plaintext),
      recipientSecret: phoneSecret,
      sealerPub: fromSecretOf ?? compPub,
      dir: dir,
      epoch: epoch,
      seq: seq,
    );
    return List<int>.filled(1073, id);
  }

  @override
  Uint8List crateApiAdminViewCryptoAdminViewOpen({
    required List<int> mySecret,
    required List<int> peerPublic,
    required int dir,
    required int epoch,
    required BigInt seq,
    required List<int> wire,
  }) {
    if (wire.length != 1073) throw Exception('open failed');
    final id = wire[0];
    final sealed = _store[id];
    if (sealed == null) throw Exception('open failed');
    if (!listEquals(mySecret, sealed.recipientSecret)) {
      throw Exception('open failed');
    }
    if (!listEquals(peerPublic, sealed.sealerPub)) {
      throw Exception('open failed');
    }
    if (dir != sealed.dir) throw Exception('open failed');
    if (epoch != sealed.epoch) throw Exception('open failed');
    if (seq.toInt() != sealed.seq) throw Exception('open failed');
    return Uint8List.fromList(sealed.plaintext);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeRustApi fake;
  setUp(() {
    fake = FakeRustApi();
    RustLib.initMock(api: fake);
  });

  tearDown(() {
    RustLib.dispose();
  });

  // Helper to create a sealed wire
  List<int> createWire(
    String plaintext, {
    List<int>? fromSecretOf,
    List<int>? toPublic,
    int dir = 2,
    int epoch = epoch,
    int seq = defaultSeq,
  }) {
    return fake.seal(
      plaintext,
      fromSecretOf: fromSecretOf,
      toPublic: toPublic,
      dir: dir,
      epoch: epoch,
      seq: seq,
    );
  }

  test('good body returns endpoint', () {
    final wire = createWire(body());
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNotNull);
    expect(result!.url, 'https://door.example.test');
    expect(result.token, 'tok-test-1');
    expect(result.exp, now + 3600);
    expect(result.issued, defaultSeq);
    expect(result.epoch, epoch);
  });

  test('trailing slash stripped', () {
    final wire = createWire(body(u: 'https://door.example.test/'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNotNull);
    expect(result!.url, 'https://door.example.test');
  });

  test('null when keys.pinned is null', () {
    final wire = createWire(body());
    final result = openAdminEndpoint(
      keys: AdminKeys(
        secret: phoneSecret,
        public: phonePub,
        published: true,
        pinnedEpoch: epoch,
      ),
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when sealed by another computer', () {
    final wire = createWire(body(), fromSecretOf: otherCompPub);
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when epoch argument is 8 while sealed with 7', () {
    final wire = createWire(body());
    final result = openAdminEndpoint(
      keys: keys,
      epoch: 8,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when seq argument differs from the sealed seq', () {
    final wire = createWire(body());
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq - 1,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when sealed with dir 1 instead of 2', () {
    final wire = createWire(body(), dir: 1);
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when plaintext is not JSON', () {
    final wire = createWire('not json');
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when v is 2', () {
    final wire = createWire(body(v: 2));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when k is status', () {
    final wire = createWire(body(k: 'status'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u is http://door.example.test', () {
    final wire = createWire(body(u: 'http://door.example.test'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u has userinfo', () {
    final wire = createWire(body(u: 'https://user:pw@door.example.test'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u has query', () {
    final wire = createWire(body(u: 'https://door.example.test/?a=1'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u has fragment', () {
    final wire = createWire(body(u: 'https://door.example.test/#f'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u is https://', () {
    final wire = createWire(body(u: 'https://'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when x is empty', () {
    final wire = createWire(body(x: ''));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when x is missing', () {
    final wire = createWire(body(x: '#omit'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when t == now', () {
    final wire = createWire(body(t: now));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u is an empty query https://door.example.test/p?', () {
    final wire = createWire(body(u: 'https://door.example.test/p?'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('null when u is an empty fragment https://door.example.test/p#', () {
    final wire = createWire(body(u: 'https://door.example.test/p#'));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('opens when t == now + 48h', () {
    final wire = createWire(body(t: now + 48 * 3600));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNotNull);
  });

  test('null when t == now + 48h + 1', () {
    final wire = createWire(body(t: now + 48 * 3600 + 1));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('opens when t == now + 1', () {
    final wire = createWire(body(t: now + 1));
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNotNull);
  });

  test('null when seq argument 0', () {
    final wire = createWire(body(), seq: 0);
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: 0,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('opens when seq == now + 600', () {
    final wire = createWire(body(), seq: now + 600);
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: now + 600,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNotNull);
  });

  test('null when seq == now + 601', () {
    final wire = createWire(body(), seq: now + 601);
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: now + 601,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });

  test('never throws: wire of length 10', () {
    final wire = List<int>.filled(10, 0);
    final result = openAdminEndpoint(
      keys: keys,
      epoch: epoch,
      seq: defaultSeq,
      wire: wire,
      nowSec: now,
    );
    expect(result, isNull);
  });
}
