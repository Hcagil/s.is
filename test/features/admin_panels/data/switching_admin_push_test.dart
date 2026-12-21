import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_push.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/switching_admin_push.dart';

class FakeRail implements AdminDirectRail {
  SupabaseClient? clientValue;
  @override
  AdminRail get rail =>
      clientValue == null ? AdminRail.cloud : AdminRail.direct;
  @override
  SupabaseClient? get client => clientValue;

  @override
  AdminPanelsRepository? get repo => null;

  @override
  AdminEndpoint? get endpoint => null;

  @override
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  }) async {
    return AdminRail.cloud;
  }

  @override
  Future<bool> savedRailDiffers(AdminRail rail) async => false;

  @override
  Future<void> reset() async {}
}

class CloudPush implements AdminPush {
  int listenCalls = 0;
  final ctl = StreamController<void>.broadcast();

  @override
  Future<Result<Stream<void>>> listen() async {
    listenCalls++;
    return Ok<Stream<void>>(ctl.stream);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no direct client: cloud join', () async {
    final rail = FakeRail()..clientValue = null;
    final cloud = CloudPush();
    final push = SwitchingAdminPush(cloud, rail);
    final r = await push.listen();
    expect(r, isA<Ok<Stream<void>>>());
    expect(cloud.listenCalls, 1);
  });

  test('direct join fails: cloud join', () async {
    final rail = FakeRail()
      ..clientValue = SupabaseClient('http://127.0.0.1:9', 'test-key');
    final cloud = CloudPush();
    final push = SwitchingAdminPush(cloud, rail);
    final r = await push.listen();
    expect(r, isA<Ok<Stream<void>>>());
    expect(cloud.listenCalls, 1);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
