import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

/// Fake tunnel server used by the tests.
class FakeDoor {
  int probes = 0;
  final List<AdminEndpoint> built = [];
  final List<http.Response Function(http.Request)> answers = [];
  Duration delay = Duration.zero;

  SupabaseClient build(AdminEndpoint e) {
    built.add(e);
    return SupabaseClient(
      e.url,
      e.token,
      httpClient: MockClient((req) async {
        if (req.url.path.endsWith('/rpc/admin_view_state')) {
          probes++;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final phoneSecret = List.filled(32, 1);
  final phonePub = List.filled(32, 2);
  final compPub = List.filled(32, 3);
  final other = List.filled(32, 9);

  late AdminKeyStore store;
  late FakeDoor door;
  late AdminTunnel tunnel;
  late int rereads;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    store = AdminKeyStore();
    door = FakeDoor();
    rereads = 0;
    tunnel = AdminTunnel(
      store,
      timeout: const Duration(milliseconds: 200),
      nowSec: () => now,
      build: door.build,
    );
  });

  Future<void> reread() async {
    rereads++;
  }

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

  final cloudLinked = AdminStatus(AdminLinkPhase.linked, epoch: 7);

  group('AdminTunnel.choose', () {
    test('all conditions hold -> direct', () async {
      await store.save(goodKeys);
      door.answers.add((req) => goodAnswer(phonePub, compPub));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.direct);
      expect(tunnel.rail, AdminRail.direct);
      expect(door.probes, 1);
      expect(rereads, 0);
    });

    test('cloud phase confirm -> cloud', () async {
      await store.save(goodKeys);
      final rail = await tunnel.choose(
        AdminStatus(AdminLinkPhase.confirm, epoch: 7),
        rereadEndpoint: reread,
      );
      expect(rail, AdminRail.cloud);
      expect(door.probes, 0);
    });

    test('no endpoint stored -> cloud', () async {
      await store.save(goodKeys.copyWith(clearEndpoint: true));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
      expect(door.probes, 0);
    });

    test('endpoint epoch mismatch -> cloud', () async {
      await store.save(goodKeys.copyWith(endpoint: ep(epoch: 6)));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
      expect(door.probes, 0);
    });

    test('endpoint exp == now + 60 -> cloud', () async {
      await store.save(goodKeys.copyWith(endpoint: ep(exp: now + 60)));
      door.answers.add((req) => goodAnswer(phonePub, compPub));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
      expect(door.probes, 0);
    });

    test('endpoint exp == now + 61 -> direct', () async {
      await store.save(goodKeys.copyWith(endpoint: ep(exp: now + 61)));
      door.answers.add((req) => goodAnswer(phonePub, compPub));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.direct);
    });

    test('probe answers epoch 8 -> cloud', () async {
      await store.save(goodKeys);
      door.answers.add((req) => goodAnswer(phonePub, compPub, epoch: 8));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
    });

    test('probe phone_pub mismatch -> cloud', () async {
      await store.save(goodKeys);
      door.answers.add((req) => goodAnswer(other, compPub));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
    });

    test('probe computer_pub mismatch -> cloud', () async {
      await store.save(goodKeys);
      door.answers.add((req) => goodAnswer(phonePub, other));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
    });

    test('probe delay > timeout -> cloud', () async {
      await store.save(goodKeys);
      door.delay = const Duration(seconds: 1);
      door.answers.add((req) => goodAnswer(phonePub, compPub));
      final sw = Stopwatch()..start();
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      sw.stop();
      expect(rail, AdminRail.cloud);
      expect(sw.elapsedMilliseconds, lessThan(900));
    });

    test('probe HTTP 500 -> cloud', () async {
      await store.save(goodKeys);
      door.answers.add((req) => errorAnswer('XX000', 500));
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
      expect(rereads, 0);
    });

    test('first 403 42501 then good -> direct', () async {
      await store.save(goodKeys);
      door.answers.addAll([
        (req) => errorAnswer('42501', 403),
        (req) => goodAnswer(phonePub, compPub),
      ]);
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.direct);
      expect(rereads, 1);
      expect(door.probes, 2);
    });

    test('first 401 PGRST301 then good -> direct', () async {
      await store.save(goodKeys);
      door.answers.addAll([
        (req) => errorAnswer('PGRST301', 401),
        (req) => goodAnswer(phonePub, compPub),
      ]);
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.direct);
      expect(rereads, 1);
      expect(door.probes, 2);
    });

    test('first 401 PGRST303 then good -> direct', () async {
      await store.save(goodKeys);
      door.answers.addAll([
        (req) => errorAnswer('PGRST303', 401),
        (req) => goodAnswer(phonePub, compPub),
      ]);
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.direct);
      expect(rereads, 1);
      expect(door.probes, 2);
    });

    test('403 42501 always -> cloud', () async {
      await store.save(goodKeys);
      door.answers.addAll([
        (req) => errorAnswer('42501', 403),
        (req) => errorAnswer('42501', 403),
      ]);
      final rail = await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      expect(rail, AdminRail.cloud);
      expect(rereads, 1);
      expect(door.probes, 2);
    });

    test('reread stores new endpoint token -> direct', () async {
      await store.save(goodKeys);
      door.answers.addAll([
        (req) => errorAnswer('42501', 403),
        (req) => req.headers['Authorization'] == 'Bearer tok-test-2'
            ? goodAnswer(phonePub, compPub)
            : errorAnswer('42501', 403),
      ]);
      await tunnel.choose(
        cloudLinked,
        rereadEndpoint: () async {
          rereads++;
          final current = (await store.load())!;
          await store.save(
            current.copyWith(
              endpoint: AdminEndpoint(
                url: 'https://door.example.test',
                token: 'tok-test-2',
                exp: now + 3600,
                issued: now,
                epoch: 7,
              ),
            ),
          );
        },
      );
      expect(door.built.last.token, 'tok-test-2');
      expect(tunnel.rail, AdminRail.direct);
      expect(rereads, 1);
      expect(door.probes, 2);
    });

    Future<void> Function() rereadWith(AdminEndpoint e) => () async {
      rereads++;
      final current = (await store.load())!;
      await store.save(current.copyWith(endpoint: e));
    };

    Future<void> run403Then(Future<void> Function() rr) async {
      await store.save(goodKeys);
      door.answers.addAll([
        (req) => errorAnswer('42501', 403),
        (req) => goodAnswer(phonePub, compPub),
      ]);
      await tunnel.choose(cloudLinked, rereadEndpoint: rr);
    }

    void expectCloudNoSecondProbe() {
      expect(tunnel.rail, AdminRail.cloud);
      expect(door.probes, 1);
      expect(rereads, 1);
    }

    test('reread gives wrong epoch -> cloud, no second probe', () async {
      await run403Then(rereadWith(ep(epoch: 8, token: 'tok-test-2')));
      expectCloudNoSecondProbe();
    });

    test('reread gives exp == now + 60 -> cloud, no second probe', () async {
      await run403Then(rereadWith(ep(exp: now + 60, token: 'tok-test-2')));
      expectCloudNoSecondProbe();
    });

    test('reread gives expired endpoint -> cloud, no second probe', () async {
      await run403Then(rereadWith(ep(exp: now - 10, token: 'tok-test-2')));
      expectCloudNoSecondProbe();
    });

    test('reread gives exp == now + 61 -> direct', () async {
      await run403Then(rereadWith(ep(exp: now + 61, token: 'tok-test-2')));
      expect(tunnel.rail, AdminRail.direct);
      expect(door.probes, 2);
      expect(rereads, 1);
    });

    test('reread leaves no stored keys -> cloud, no second probe', () async {
      await run403Then(() async {
        rereads++;
        FlutterSecureStorage.setMockInitialValues({});
      });
      expectCloudNoSecondProbe();
    });

    test(
      'reread leaves keys without endpoint -> cloud, no second probe',
      () async {
        await run403Then(() async {
          rereads++;
          await store.save(
            AdminKeys(
              secret: phoneSecret,
              public: phonePub,
              pinned: compPub,
              published: true,
              ownerSet: true,
              pinnedEpoch: 7,
            ),
          );
        });
        expectCloudNoSecondProbe();
      },
    );

    test('after direct choose, reset() -> cloud', () async {
      await store.save(goodKeys);
      door.answers.add((req) => goodAnswer(phonePub, compPub));
      await tunnel.choose(cloudLinked, rereadEndpoint: reread);
      await tunnel.reset();
      expect(tunnel.rail, AdminRail.cloud);
    });

    test('savedRailDiffers logic', () async {
      await store.save(goodKeys.copyWith(directRail: false));
      expect(await tunnel.savedRailDiffers(AdminRail.direct), true);
      expect(await tunnel.savedRailDiffers(AdminRail.cloud), false);

      await store.save(goodKeys.copyWith(directRail: true));
      expect(await tunnel.savedRailDiffers(AdminRail.direct), false);
    });
  });
}
