@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';

SupabaseAdminPanelsRepository _repoOn(SupabaseClient c, AdminKeyStore store) =>
    SupabaseAdminPanelsRepository(c, store);

class CountingClient extends http.BaseClient {
  CountingClient(this._inner);
  final http.Client _inner;
  int setKeyCalls = 0;
  bool failSetKey = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.path.endsWith('/admin_view_set_phone_key')) {
      setKeyCalls++;
      if (failSetKey) {
        throw const SocketException('network down');
      }
    }
    return _inner.send(request);
  }
}

Future<AdminKeys> simulateUpgrade(AdminKeyStore store) async {
  final before = await store.load();
  final upgraded = AdminKeys(
    secret: before!.secret,
    public: before.public,
    pinned: before.pinned,
    published: before.published,
    pinnedEpoch: before.pinnedEpoch,
    upEpoch: before.upEpoch,
    upSeq: before.upSeq,
    downEpoch: before.downEpoch,
    downSeq: before.downSeq,
    ownerSet: false,
  );
  await store.save(upgraded);
  return upgraded;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    HttpOverrides.global = null;
    await RustLib.init();
  });

  late CountingClient counting;
  late SupabaseClient ownerClient;
  late AdminKeyStore store;
  late SupabaseAdminPanelsRepository repo;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    counting = CountingClient(http.Client());
    ownerClient = SupabaseClient(
      _url,
      _key,
      httpClient: counting,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    await ownerClient.auth.signInWithPassword(
      email: 'avowner@sis.test',
      password: _pw,
    );
    expect(await ownerClient.rpc('activate_session'), isTrue);
    store = AdminKeyStore(FlutterSecureStorage());
    repo = _repoOn(ownerClient, store);
  });

  tearDown(() async {
    await ownerClient.dispose();
    counting.close();
  });

  test('startLink leaves ownerSet true', () async {
    final res = await repo.startLink();
    expect(res, isA<Ok<AdminStatus>>());
    expect(
      counting.setKeyCalls,
      1,
      reason: 'startLink sets the owner key once and needs no second call',
    );
    final k = await store.load();
    expect(k, isNotNull);
    expect(k!.ownerSet, isTrue);
  });

  test(
    'first status after upgrade calls set_phone_key once and saves ownerSet',
    () async {
      await repo.startLink();
      counting.setKeyCalls = 0;
      final before = await simulateUpgrade(store);
      final res = await repo.status();
      expect(res, isA<Ok<AdminStatus?>>());
      expect(counting.setKeyCalls, 1);
      final after = await store.load();
      expect(after, isNotNull);
      expect(after!.ownerSet, isTrue);
      expect(after.public, before.public);
      expect(after.upEpoch, before.upEpoch);
      expect(after.upSeq, before.upSeq);
      expect(after.downEpoch, before.downEpoch);
      expect(after.downSeq, before.downSeq);
      expect(after.pinnedEpoch, before.pinnedEpoch);
      // second status should not call again
      await repo.status();
      expect(counting.setKeyCalls, 1);
    },
  );

  test('no call when ownerSet already true', () async {
    await repo.startLink();
    counting.setKeyCalls = 0;
    final res = await repo.status();
    expect(res, isA<Ok<AdminStatus?>>());
    expect(counting.setKeyCalls, 0);
  });

  test(
    'RPC failure leaves ownerSet false and retries on next status',
    () async {
      await repo.startLink();
      counting.setKeyCalls = 0;
      await simulateUpgrade(store);
      counting.failSetKey = true;
      await repo.status(); // ignore result
      expect(counting.setKeyCalls, 1);
      final k1 = await store.load();
      expect(k1, isNotNull);
      expect(k1!.ownerSet, isFalse);
      counting.failSetKey = false;
      await repo.status();
      expect(counting.setKeyCalls, 2);
      final k2 = await store.load();
      expect(k2, isNotNull);
      expect(k2!.ownerSet, isTrue);
    },
  );
}
