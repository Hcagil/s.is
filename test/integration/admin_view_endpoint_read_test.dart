@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/api/admin_view_crypto.dart' as crypto;
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/admin_bytes.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';

Future<SupabaseClient> _signedIn(String email) async {
  final c = SupabaseClient(
    _url,
    _key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  await c.auth.signInWithPassword(email: email, password: _pw);
  expect(await c.rpc('activate_session'), isTrue);
  return c;
}

late SupabaseClient owner;
late SupabaseClient bridge;

SupabaseAdminPanelsRepository _repoOn(SupabaseClient c, AdminKeyStore store) =>
    SupabaseAdminPanelsRepository(c, store);

Future<int> _bridgeSetKey(List<int> pub) async => await bridge.rpc(
  'admin_view_bridge_set_key',
  params: {'p_pub': byteaParam(pub)},
) as int;

Future<void> _bridgeSetEndpoint(int epoch, int seq, List<int> wire) =>
    bridge.rpc<void>(
      'admin_view_bridge_set_endpoint',
      params: {'p_epoch': epoch, 'p_seq': seq, 'p_body': byteaParam(wire)},
    );

class _Phone {
  _Phone(this.repo, this.store, this.b, this.phonePub, this.epoch);
  final SupabaseAdminPanelsRepository repo;
  final AdminKeyStore store;
  final crypto.AdminViewKeyPair b;
  final List<int> phonePub;
  final int epoch;
}

Future<_Phone> _link() async {
  FlutterSecureStorage.setMockInitialValues({});
  final store = AdminKeyStore();
  final repo = _repoOn(owner, store);
  expect(await repo.startLink(), isA<Ok<AdminStatus>>());
  final phonePub = (await store.load())!.public;
  final b = crypto.adminViewGenerateKeypair();
  await _bridgeSetKey(b.public);
  final st = ((await repo.status()) as Ok<AdminStatus?>).value!;
  expect(st.phase, AdminLinkPhase.confirm);
  expect(st.code, hasLength(60));
  expect(
    st.code,
    crypto.adminViewCode(phonePublic: phonePub, computerPublic: b.public),
  );
  final done = ((await repo.confirmLink(st.code!)) as Ok<AdminStatus>).value;
  expect(done.phase, AdminLinkPhase.linked);
  return _Phone(repo, store, b, phonePub, done.epoch);
}

Future<void> _putEndpoint(
  _Phone p, {
  required List<int> secret,
  required int seq,
  required String url,
  required String token,
  required int exp,
}) async {
  final wire = crypto.adminViewSeal(
    mySecret: secret,
    peerPublic: p.phonePub,
    dir: 2,
    epoch: p.epoch,
    seq: BigInt.from(seq),
    plaintext: utf8.encode(
      jsonEncode({'v': 1, 'k': 'endpoint', 'u': url, 'x': token, 't': exp}),
    ),
  );
  await _bridgeSetEndpoint(p.epoch, seq, wire);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    HttpOverrides.global = null;
    await RustLib.init();
    owner = await _signedIn('avowner@sis.test');
    bridge = await _signedIn('avbridge@sis.test');
  });
  tearDownAll(() async {
    await owner.dispose();
    await bridge.dispose();
  });

  test('a real endpoint row is read, opened and saved by the app', () async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final p = await _link();
    expect((await p.store.load())!.endpoint, isNull);
    await _putEndpoint(
      p,
      secret: p.b.secret,
      seq: nowSec - 5,
      url: 'https://door.example.test',
      token: 'tok-real-1',
      exp: nowSec + 3600,
    );
    await p.repo.refreshEndpoint(force: true);
    final keys = await p.store.load();
    expect(keys, isNotNull);
    final ep = keys!.endpoint;
    expect(ep, isNotNull);
    expect(ep!.url, 'https://door.example.test');
    expect(ep.token, 'tok-real-1');
    expect(ep.exp, nowSec + 3600);
    expect(ep.issued, nowSec - 5);
    expect(ep.epoch, p.epoch);
  });

  test('a newer endpoint row replaces the saved one', () async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final p = await _link();
    await _putEndpoint(
      p,
      secret: p.b.secret,
      seq: nowSec - 5,
      url: 'https://door.example.test',
      token: 'tok-real-1',
      exp: nowSec + 3600,
    );
    await p.repo.refreshEndpoint(force: true);
    await _putEndpoint(
      p,
      secret: p.b.secret,
      seq: nowSec - 2,
      url: 'https://door.example.test',
      token: 'tok-real-2',
      exp: nowSec + 3600,
    );
    await p.repo.refreshEndpoint(force: true);
    final ep = (await p.store.load())!.endpoint!;
    expect(ep.token, 'tok-real-2');
    expect(ep.issued, nowSec - 2);
  });

  test('an endpoint row sealed by another key is not saved', () async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final p = await _link();
    final other = crypto.adminViewGenerateKeypair();
    await _putEndpoint(
      p,
      secret: other.secret,
      seq: nowSec - 5,
      url: 'https://door.example.test',
      token: 'tok-real-1',
      exp: nowSec + 3600,
    );
    await p.repo.refreshEndpoint(force: true);
    expect((await p.store.load())!.endpoint, isNull);
  });
}
