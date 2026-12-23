@Tags(['vmservice'])
library;

import 'dart:convert';
import 'dart:developer';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_road_http.dart';

// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

const door = 'door-7f3a.example.test';
const token = 'tok-private-1';

late VmService svc;
final records = <LogRecord>[];

Future<void> _waitForLog() async {
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

String _joinTexts() => texts().join('\n');

List<String> texts() => [
  for (final r in records)
    '${r.message?.valueAsString} ${r.error?.valueAsString}',
];

bool down = false;

MockClient failing(String host) => MockClient((req) async {
  if (req.url.path.endsWith('/rpc/admin_view_state') && !down) {
    return http.Response(
      jsonEncode([
        {'epoch': 7, 'phone_pub': pubHex(2), 'computer_pub': pubHex(3)},
      ]),
      200,
      headers: {'content-type': 'application/json'},
      request: req,
    );
  }
  throw http.ClientException('Failed host lookup $host with $token', req.url);
});

Future<SwitchingAdminPanelsRepository> direct() async {
  RustLib.initMock(api: LinkRustApi());
  addTearDown(RustLib.dispose);
  final rig = DoorRig();
  await rig.saveKeys(token: token);
  final tunnel = AdminTunnel(
    rig.store,
    timeout: const Duration(seconds: 5),
    nowSec: () => rig.nowSec,
    build: (e) =>
        SupabaseClient('https://$door', token, httpClient: failing(door)),
  );
  final repo = SwitchingAdminPanelsRepository(rig.cloud, tunnel);
  await repo.status();
  expect(tunnel.rail, AdminRail.direct, reason: 'setup: direct road');
  records.clear();
  return repo;
}

void main() {
  setUpAll(() async {
    final uri = (await Service.getInfo()).serverWebSocketUri;
    if (uri == null) fail('run with flutter test --enable-vmservice');
    svc = await vmServiceConnectUri(uri.toString());
    svc.onLoggingEvent.listen((e) => records.add(e.logRecord!));
    await svc.streamListen(EventStreams.kLogging);
  });

  tearDownAll(() => svc.dispose());
  setUp(() {
    records.clear();
    down = false;
  });

  test('a failed direct fetch logs its error type only', () async {
    final repo = await direct();
    final r = await repo.fetch(0);
    await _waitForLog();
    expect(r, isA<Err<Object?>>());
    expect(texts(), isNotEmpty, reason: 'something is logged');
    expect(_joinTexts(), contains('ClientException'));
    for (final secret in [door, token, 'https://', 'Failed host lookup']) {
      expect(_joinTexts(), isNot(contains(secret)));
    }
    final message = (r as Err<Object?>).failure.message;
    expect(message, isNot(contains(door)));
    expect(message, isNot(contains(token)));
  });

  test('a failed direct send logs its error type only', () async {
    final repo = await direct();
    final r = await repo.send({'kind': 'resync'});
    await _waitForLog();
    expect(r, isA<Err<Object?>>());
    expect(texts(), isNotEmpty, reason: 'something is logged');
    expect(_joinTexts(), contains('ClientException'));
    for (final secret in [door, token, 'https://', 'Failed host lookup']) {
      expect(_joinTexts(), isNot(contains(secret)));
    }
    final message = (r as Err<Object?>).failure.message;
    expect(message, isNot(contains(door)));
    expect(message, isNot(contains(token)));
  });

  test(
    'a failed state question of the door logs no address and no token',
    () async {
      final repo = await direct();
      down = true;
      final r = await repo.fetch(0);
      await _waitForLog();
      expect(r, isA<Err<Object?>>());
      for (final secret in [door, token, 'https://', 'Failed host lookup']) {
        expect(_joinTexts(), isNot(contains(secret)));
      }
    },
  );

  test('guard: the cloud road still logs its text', () async {
    RustLib.initMock(api: LinkRustApi());
    addTearDown(RustLib.dispose);
    final rig = DoorRig();
    await rig.saveKeys();
    down = false;
    final repo = SupabaseAdminPanelsRepository(
      SupabaseClient(
        'https://cloud.example.test',
        'tok-cloud',
        httpClient: failing('cloud.example.test'),
      ),
      rig.store,
    );
    await repo.fetch(0);
    await _waitForLog();
    expect(_joinTexts(), contains('Failed host lookup'));
  });
}
