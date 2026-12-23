import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';

class RecRepo implements AdminCloudRepository {
  Result<AdminStatus?> statusResult = const Ok(
    AdminStatus(AdminLinkPhase.linked, epoch: 7),
  );
  Result<List<AdminRow>> fetchResult = const Ok(<AdminRow>[]);
  Result<AdminSentRef?> sendResult = const Ok(AdminSentRef(7, 1));
  Completer<void>? sendHold;
  List<int> fetchCalls = [];
  List<Map<String, Object?>> sent = [];
  List<int> downSeqAsked = [];
  List<(int, int)> saved = [];
  int statusCalls = 0;
  int startCalls = 0;
  int confirmCalls = 0;
  int forgetCalls = 0;
  int refreshCalls = 0;

  @override
  Future<Result<AdminStatus?>> status() async {
    statusCalls++;
    return statusResult;
  }

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    fetchCalls.add(afterId);
    return fetchResult;
  }

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    sent.add(message);
    if (sendHold != null) await sendHold!.future;
    return sendResult;
  }

  @override
  Future<int> lastDownSeq(int epoch) async {
    downSeqAsked.add(epoch);
    return 3;
  }

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async {
    saved.add((epoch, seq));
  }

  @override
  Future<void> forget() async {
    forgetCalls++;
  }

  @override
  Future<void> refreshEndpoint({bool force = false}) async {
    refreshCalls++;
  }

  @override
  Future<Result<AdminStatus>> startLink() async {
    startCalls++;
    return const Ok(AdminStatus(AdminLinkPhase.confirm, epoch: 7));
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async {
    confirmCalls++;
    return const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 7));
  }
}

class FakeRail implements AdminDirectRail {
  AdminRail next = AdminRail.cloud;
  bool differs = false;
  bool callReread = false;
  final RecRepo direct = RecRepo();
  AdminRail _rail = AdminRail.cloud;
  int chooseCalls = 0;
  int resetCalls = 0;
  AdminStatus? seenCloud;

  @override
  AdminRail get rail => _rail;

  @override
  AdminPanelsRepository? get repo => _rail == AdminRail.direct ? direct : null;

  @override
  SupabaseClient? get client => null;

  @override
  AdminEndpoint? get endpoint => _rail == AdminRail.direct
      ? AdminEndpoint(
          url: 'https://door.example.test',
          token: 'tok-test-1',
          exp: 1800003600,
          issued: 1800000000,
          epoch: 7,
        )
      : null;

  @override
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  }) async {
    chooseCalls++;
    seenCloud = cloud;
    if (callReread) await rereadEndpoint();
    _rail = next;
    return next;
  }

  @override
  Future<bool> savedRailDiffers(AdminRail rail) async => differs;

  @override
  Future<void> reset() async {
    resetCalls++;
    _rail = AdminRail.cloud;
  }

  int dropCalls = 0;

  @override
  Future<void> drop() async {
    dropCalls++;
    _rail = AdminRail.cloud;
  }
}

void main() {
  late RecRepo cloud;
  late FakeRail rail;
  late SwitchingAdminPanelsRepository repo;

  setUp(() {
    cloud = RecRepo();
    rail = FakeRail();
    repo = SwitchingAdminPanelsRepository(cloud, rail);
  });

  test('direct + differs=true', () async {
    rail.next = AdminRail.direct;
    rail.differs = true;
    final r = await repo.status();
    expect(r, isA<Ok<AdminStatus?>>());
    final status = (r as Ok<AdminStatus?>).value!;
    expect(status.phase, AdminLinkPhase.linked);
    expect(status.epoch, 7);
    expect(status.rail, AdminRail.direct);
    expect(status.railChanged, true);
    expect(rail.chooseCalls, 1);
    expect(rail.seenCloud!.epoch, 7);
    expect(cloud.statusCalls, 1);
  });

  test('direct + differs=false', () async {
    rail.next = AdminRail.direct;
    rail.differs = false;
    final r = await repo.status();
    expect(r, isA<Ok<AdminStatus?>>());
    final status = (r as Ok<AdminStatus?>).value!;
    expect(status.railChanged, false);
  });

  test('cloud.statusResult = Err', () async {
    cloud.statusResult = Err(NetworkFailure('x'));
    final r = await repo.status();
    expect(r, isA<Err<AdminStatus?>>());
  });

  test('rail.callReread = true', () async {
    rail.callReread = true;
    rail.next = AdminRail.direct;
    await repo.status();
    expect(cloud.refreshCalls, 1);
  });

  test('no status(): fetch(4)', () async {
    await repo.fetch(4);
    expect(cloud.fetchCalls, [4]);
    expect(rail.direct.fetchCalls, isEmpty);
  });

  test('direct: fetch, send, lastDownSeq, saveLastDownSeq', () async {
    rail.next = AdminRail.direct;
    await repo.status();
    await repo.fetch(5);
    await repo.send({'kind': 'x'});
    await repo.lastDownSeq(7);
    await repo.saveLastDownSeq(7, 9);
    expect(rail.direct.fetchCalls, [5]);
    expect(rail.direct.sent.length, 1);
    expect(rail.direct.downSeqAsked, [7]);
    expect(rail.direct.saved, [(7, 9)]);
    expect(cloud.fetchCalls, isEmpty);
    expect(cloud.sent, isEmpty);
    expect(cloud.downSeqAsked, isEmpty);
    expect(cloud.saved, isEmpty);
  });

  test('direct: fetchResult = Err', () async {
    rail.next = AdminRail.direct;
    await repo.status();
    rail.direct.fetchResult = Err(NetworkFailure('x'));
    final r = await repo.fetch(0);
    expect(r, isA<Err<List<AdminRow>>>());
    expect(cloud.fetchCalls, isEmpty);
  });

  test('direct: sendResult = Err', () async {
    rail.next = AdminRail.direct;
    await repo.status();
    rail.direct.sendResult = Err(NetworkFailure('x'));
    final r = await repo.send({'kind': 'x'});
    expect(r, isA<Err<AdminSentRef?>>());
    expect(cloud.sent, isEmpty);
  });

  test('next cloud: fetch, send, lastDownSeq, saveLastDownSeq', () async {
    rail.next = AdminRail.cloud;
    await repo.status();
    await repo.fetch(1);
    await repo.send({'kind': 'x'});
    await repo.lastDownSeq(2);
    await repo.saveLastDownSeq(2, 3);
    expect(cloud.fetchCalls, [1]);
    expect(cloud.sent.length, 1);
    expect(cloud.downSeqAsked, [2]);
    expect(cloud.saved, [(2, 3)]);
    expect(rail.direct.fetchCalls, isEmpty);
    expect(rail.direct.sent, isEmpty);
    expect(rail.direct.downSeqAsked, isEmpty);
    expect(rail.direct.saved, isEmpty);
  });

  test('direct: startLink, confirmLink', () async {
    rail.next = AdminRail.direct;
    await repo.status();
    await repo.startLink();
    await repo.confirmLink('c');
    expect(cloud.startCalls, 1);
    expect(cloud.confirmCalls, 1);
    expect(rail.direct.startCalls, 0);
    expect(rail.direct.confirmCalls, 0);
  });

  test('direct: forget', () async {
    rail.next = AdminRail.direct;
    await repo.status();
    await repo.forget();
    expect(cloud.forgetCalls, 1);
    expect(rail.resetCalls, 1);
    expect(rail.direct.forgetCalls, 0);
    await repo.fetch(2);
    expect(cloud.fetchCalls, [2]);
  });

  test('lock: sendHold', () async {
    rail.next = AdminRail.direct;
    await repo.status();
    rail.direct.sendHold = Completer<void>();
    final s = repo.send({'kind': 'x'});
    final f = repo.forget();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(cloud.forgetCalls, 0);
    rail.direct.sendHold!.complete();
    await s;
    await f;
    expect(cloud.forgetCalls, 1);
  });
}
