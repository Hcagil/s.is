import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_endpoint_race_rig.dart';

/// Helper to create a good probe answer.
http.Response goodAnswer(
  List<int> phonePub,
  List<int> compPub, {
  int epoch = 7,
}) {
  String hex(List<int> b) =>
      r'\x' + b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return http.Response(
    jsonEncode([
      {
        'epoch': epoch,
        'phone_pub': hex(phonePub),
        'computer_pub': hex(compPub),
      },
    ]),
    200,
    headers: {'content-type': 'application/json'},
  );
}

/// HeldCloud from admin_endpoint_refresh_race_test.dart
class HeldCloud implements AdminCloudRepository {
  HeldCloud(this.real);
  final SupabaseAdminPanelsRepository real;

  @override
  Future<Result<AdminStatus?>> status() async =>
      const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 7));

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async =>
      real.fetch(afterId);

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async =>
      real.send(message);

  @override
  Future<int> lastDownSeq(int epoch) async => real.lastDownSeq(epoch);

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async =>
      real.saveLastDownSeq(epoch, seq);

  @override
  Future<void> forget() async => real.forget();

  @override
  Future<void> refreshEndpoint({bool force = false}) async =>
      real.refreshEndpoint(force: force);

  @override
  Future<Result<AdminStatus>> startLink() async => real.startLink();

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async =>
      real.confirmLink(shownCode);
}

final String goodBody = goodAnswer(
  List<int>.filled(32, 2),
  List<int>.filled(32, 3),
).body;

/// The direct road's server: the probe waits for [hold], then answers ok.
class HeldDoor {
  int requests = 0;
  final Completer<void> reached = Completer<void>();
  final Completer<void> hold = Completer<void>();

  SupabaseClient build(AdminEndpoint e) => SupabaseClient(
    e.url,
    e.token,
    httpClient: MockClient((req) async {
      requests++;
      if (req.url.path.endsWith('/rpc/admin_view_state')) {
        if (!reached.isCompleted) reached.complete();
        await hold.future;
        return http.Response(
          goodBody,
          200,
          headers: {'content-type': 'application/json'},
          request: req,
        );
      }
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
        request: req,
      );
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const five = Duration(seconds: 5);
  late EndpointRig rig;
  late AdminKeyStore store;
  late HeldDoor door;
  late AdminTunnel tunnel;
  late SwitchingAdminPanelsRepository repo;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    rig = EndpointRig();
    RustLib.initMock(api: rig.fake);
    store = AdminKeyStore();
    await store.save(rig.keysWith(directRail: false));
    door = HeldDoor();
    tunnel = AdminTunnel(
      store,
      timeout: const Duration(seconds: 5),
      nowSec: () => rig.nowSec,
      build: door.build,
    );
    repo = SwitchingAdminPanelsRepository(
      HeldCloud(SupabaseAdminPanelsRepository(rig.client, store)),
      tunnel,
    );
  });

  tearDown(() async {
    RustLib.dispose();
  });

  test(
    'a wipe during the probe: the road stays cloud when the probe answers ok',
    () async {
      final st = repo.status();
      await door.reached.future.timeout(five);
      final wiped = repo.forget();
      await pumpEventQueue();
      door.hold.complete();
      await st.timeout(five);
      await wiped.timeout(five);
      expect(await store.load(), isNull, reason: 'control: the wipe landed');
      expect(tunnel.rail, AdminRail.cloud);
      expect(tunnel.client, isNull, reason: 'a client holds the old token');
      expect(tunnel.repo, isNull);
    },
  );

  test(
    'a wipe during the probe: nothing is sent to the direct road afterwards',
    () async {
      final st = repo.status();
      await door.reached.future.timeout(five);
      final wiped = repo.forget();
      await pumpEventQueue();
      door.hold.complete();
      await st.timeout(five);
      await wiped.timeout(five);
      final before = door.requests;
      await repo.fetch(0).timeout(five);
      await repo.send({'kind': 'resync'}).timeout(five);
      expect(
        door.requests,
        before,
        reason: 'no request with the old token after the wipe',
      );
    },
  );

  test(
    'guard: without a wipe the same probe answer makes the road direct',
    () async {
      final st = repo.status();
      await door.reached.future.timeout(five);
      door.hold.complete();
      await st.timeout(five);
      expect(tunnel.rail, AdminRail.direct);
      expect(tunnel.client, isNotNull);
      final before = door.requests;
      await repo.fetch(0).timeout(five);
      expect(door.requests, greaterThan(before));
    },
  );

  test(
    'guard: a wipe after the road became direct takes it back to cloud',
    () async {
      final st = repo.status();
      await door.reached.future.timeout(five);
      door.hold.complete();
      await st.timeout(five);
      expect(tunnel.rail, AdminRail.direct);
      final wiped = repo.forget();
      await wiped.timeout(five);
      expect(tunnel.rail, AdminRail.cloud);
      expect(tunnel.client, isNull);
    },
  );
}
