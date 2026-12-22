import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

/// Fake tunnel server used by the tests.
class FakeDoor {
  int probes = 0;
  int calls = 0;
  bool revoked = false;
  final List<AdminEndpoint> built = [];
  final List<http.Response Function(http.Request)> answers = [];
  Duration delay = Duration.zero;

  SupabaseClient build(AdminEndpoint e) {
    built.add(e);
    return SupabaseClient(
      e.url,
      e.token,
      httpClient: MockClient((req) async {
        final isProbe = req.url.path.endsWith('/rpc/admin_view_state');
        if (isProbe) probes++;
        if (revoked) {
          final r = errorAnswer('PGRST301', 401);
          return http.Response(
            r.body,
            r.statusCode,
            headers: r.headers,
            request: req,
          );
        }
        if (isProbe) {
          await Future.delayed(delay);
          final next = answers.length > 1 ? answers.removeAt(0) : answers.first;
          final r = next(req);
          return http.Response(
            r.body,
            r.statusCode,
            headers: r.headers,
            request: req,
          );
        }
        calls++;
        return http.Response(
          '[]',
          200,
          request: req,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  }
}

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

/// Helper to create an error answer.
http.Response errorAnswer(String code, int status) {
  return http.Response(
    jsonEncode({'code': code, 'message': 'x', 'details': null, 'hint': null}),
    status,
    headers: {'content-type': 'application/json'},
  );
}

const now = 1800000000;

/// Helper to create an AdminEndpoint.
AdminEndpoint ep({
  int exp = now + 3600,
  int epoch = 7,
  String token = 'tok-test-1',
}) => AdminEndpoint(
  url: 'https://door.example.test',
  token: token,
  exp: exp,
  issued: now - 5,
  epoch: epoch,
);

/// Fake cloud repository.
class CloudRepo implements AdminCloudRepository {
  final List<int> fetchCalls = [];
  final List<Map<String, Object?>> sent = [];
  int refreshCalls = 0;

  @override
  Future<Result<AdminStatus?>> status() async =>
      Ok(AdminStatus(AdminLinkPhase.linked, epoch: 7));

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    fetchCalls.add(afterId);
    return Ok(<AdminRow>[]);
  }

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    sent.add(message);
    return Ok(AdminSentRef(7, 1));
  }

  @override
  Future<void> refreshEndpoint({bool force = false}) async {
    refreshCalls++;
  }

  @override
  Future<int> lastDownSeq(int epoch) async => 0;

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async {}

  @override
  Future<void> forget() async {}

  @override
  Future<Result<AdminStatus>> startLink() async =>
      Ok(AdminStatus(AdminLinkPhase.linked, epoch: 7));

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async =>
      Ok(AdminStatus(AdminLinkPhase.linked, epoch: 7));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final phoneSecret = List.filled(32, 1);
  final phonePub = List.filled(32, 2);
  final compPub = List.filled(32, 3);

  late AdminKeyStore store;
  late FakeDoor door;
  late AdminTunnel tunnel;
  late CloudRepo cloud;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    store = AdminKeyStore();
    door = FakeDoor();
    cloud = CloudRepo();
    tunnel = AdminTunnel(
      store,
      timeout: const Duration(milliseconds: 200),
      nowSec: () => now,
      build: door.build,
    );
  });

  final goodEndpoint = ep();

  final goodKeys = AdminKeys(
    secret: phoneSecret,
    public: phonePub,
    pinned: compPub,
    published: true,
    ownerSet: true,
    pinnedEpoch: 7,
    endpoint: goodEndpoint,
  );

  group('SwitchingAdminPanelsRepository', () {
    test('token revoked mid-session: next status picks cloud and work goes on there', () async {
      await store.save(goodKeys);
      door.answers.add((req) => goodAnswer(phonePub, compPub));
      final repo = SwitchingAdminPanelsRepository(cloud, tunnel);

      final s1 = await repo.status();
      expect(s1, isA<Ok<AdminStatus?>>());
      final status1 = (s1 as Ok<AdminStatus?>).value!;
      expect(status1.rail, AdminRail.direct);

      final r1 = await repo.fetch(0);
      expect(r1, isA<Ok<List<AdminRow>>>());
      expect(door.calls, greaterThanOrEqualTo(1));
      expect(cloud.fetchCalls, isEmpty);

      door.revoked = true;

      final r2 = await repo.fetch(0);
      expect(r2, isA<Err<List<AdminRow>>>());
      expect(cloud.fetchCalls, isEmpty);

      final s2 = await repo.status();
      expect(s2, isA<Ok<AdminStatus?>>());
      final status2 = (s2 as Ok<AdminStatus?>).value!;
      expect(status2.rail, AdminRail.cloud);
      expect(status2.phase, AdminLinkPhase.linked);
      // New rule: the address is read again at the normal time, not at once.
      expect(cloud.refreshCalls, 0);

      final r3 = await repo.fetch(0);
      expect(r3, isA<Ok<List<AdminRow>>>());
      expect(cloud.fetchCalls, [0]);

      final sendRes = await repo.send({'kind': 'x'});
      expect(sendRes, isA<Ok<AdminSentRef?>>());
      expect(cloud.sent.length, 1);

      final s3 = await repo.status();
      expect(s3, isA<Ok<AdminStatus?>>());
      final status3 = (s3 as Ok<AdminStatus?>).value!;
      expect(status3.rail, AdminRail.cloud);
    });

    test('no stored endpoint: cloud only, no probe', () async {
      await store.save(goodKeys.copyWith(clearEndpoint: true));
      final repo = SwitchingAdminPanelsRepository(cloud, tunnel);

      final s = await repo.status();
      expect(s, isA<Ok<AdminStatus?>>());
      final status = (s as Ok<AdminStatus?>).value!;
      expect(status.rail, AdminRail.cloud);
      expect(door.probes, 0);

      final r = await repo.fetch(3);
      expect(r, isA<Ok<List<AdminRow>>>());
      expect(cloud.fetchCalls, [3]);
      expect(door.calls, 0);
    });
  });
}
