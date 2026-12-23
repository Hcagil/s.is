import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/drift_admin_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import '../../chat/data/store/store_harness.dart';
import 'admin_fakes.dart';

class RecRepo implements AdminCloudRepository {
  Result<AdminStatus?> statusResult = const Ok(
    AdminStatus(AdminLinkPhase.linked, epoch: 1),
  );
  Result<List<AdminRow>> fetchResult = const Ok(<AdminRow>[]);
  Result<AdminSentRef?> sendResult = const Ok(AdminSentRef(1, 1));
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
    return const Ok(AdminStatus(AdminLinkPhase.confirm, epoch: 1));
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async {
    confirmCalls++;
    return const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 1));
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
          token: 'zq-door-tok-58Hv',
          exp: 1800003600,
          issued: 1800000000,
          epoch: 1,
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

  @override
  Future<void> drop() async => _rail = AdminRail.cloud;
}

const tok = 'zq-door-tok-58Hv';

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore m;
  late RecRepo cloud;
  late FakeRail rail;
  late SwitchingAdminPanelsRepository repo;
  late ProviderContainer c;
  late AdminPanelsController ctrl;

  // The controller saves the snapshot after refresh returns; wait for the real write.
  Future<void> waitSaved() async {
    for (var i = 0; i < 100; i++) {
      if (await DriftAdminSnapshotStore(m).load() != null) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<String> dumpAll() async {
    return await m.run<String>('', (db) async {
      final tables = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type='table'")
          .get();
      final sb = StringBuffer();
      for (final t in tables) {
        final name = t.data['name'] as String;
        final rows = await db.customSelect('SELECT * FROM "$name"').get();
        for (final r in rows) {
          for (final v in r.data.values) {
            if (v is List<int>) {
              sb.write(String.fromCharCodes(v));
            } else {
              sb.write('$v');
            }
          }
        }
      }
      return sb.toString();
    });
  }

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    m = h.open(owner: 'owner-1', key: key);
    cloud = RecRepo();
    rail = FakeRail();
    repo = SwitchingAdminPanelsRepository(cloud, rail);
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(
          DriftAdminSnapshotStore(m),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  test('direct rail refresh: the token is in no table', () async {
    rail.next = AdminRail.direct;
    rail.direct.fetchResult = Ok([
      // seq above lastDownSeq (3), so the row is new.
      snapRow(1, 4, epoch: 1, cursor: 5, items: [qItem('Q-1')]),
    ]);
    await ctrl.open('reason');
    await ctrl.refresh();
    await waitSaved();
    final saved = await DriftAdminSnapshotStore(m).load();
    expect(saved, isNotNull);
    expect(rail.direct.fetchCalls, isNotEmpty);
    final all = await dumpAll();
    expect(all, contains('Q-1'));
    expect(all, isNot(contains(tok)));
  });

  test('control: an item field that holds the token does show up', () async {
    rail.next = AdminRail.direct;
    rail.direct.fetchResult = Ok([
      snapRow(
        1,
        4,
        epoch: 1,
        cursor: 5,
        items: [
          AdminItem(
            id: 'q:Q-2',
            kind: 'question',
            seq: 1,
            removed: false,
            fields: {
              'id': 'Q-2',
              'question': tok,
              'answers': ['a', 'b'],
            },
          ),
        ],
      ),
    ]);
    await ctrl.open('reason');
    await ctrl.refresh();
    await waitSaved();
    final all = await dumpAll();
    expect(all, contains(tok));
  });
}
