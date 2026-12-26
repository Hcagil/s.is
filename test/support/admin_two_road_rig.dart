// test/support/admin_two_road_rig.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../features/admin_panels/application/admin_fakes.dart';

/// Record of phone state that survives restarts.
class PhoneRecord {
  int cloudSeq = 0;
  int directSeq = 0;
  bool directRail = false;
}

/// Fake cloud repository that can be used for both cloud and direct.
class RoadServer implements AdminCloudRepository {
  RoadServer(this.phone, {required this.isDirect});
  final PhoneRecord phone;
  final bool isDirect;

  final List<AdminRow> rows = [];
  List<AdminRow> snapshotOnResync = [];
  Failure? resyncFailure;

  /// The owner's own messages in the order they reached this road.
  final List<Map<String, Object?>> sent = [];

  /// When set, an own message is recorded but answered with this failure.
  Failure? sendFailure;
  final List<int> fetchCalls = [];
  int resyncs = 0;
  int _upSeq = 0;
  Completer<void>? _hold;
  Completer<void> reached = Completer<void>();

  void parkNextFetch() {
    reached = Completer<void>();
    _hold = Completer<void>();
  }

  void release() {
    _hold?.complete();
    _hold = null;
  }

  @override
  Future<Result<AdminStatus?>> status() async {
    return const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 1));
  }

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    fetchCalls.add(afterId);
    final answer = rows.where((r) => r.id > afterId).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final hold = _hold;
    if (hold != null && !reached.isCompleted) {
      reached.complete();
      await hold.future;
    }
    return Ok(answer);
  }

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    if (message['kind'] == 'resync') {
      resyncs++;
      if (resyncFailure != null) return Err(resyncFailure!);
      rows.addAll(snapshotOnResync);
      snapshotOnResync = [];
    } else {
      sent.add(message);
      if (sendFailure != null) return Err(sendFailure!);
    }
    _upSeq++;
    return Ok(AdminSentRef(1, _upSeq));
  }

  @override
  Future<int> lastDownSeq(int epoch) async {
    return isDirect ? phone.directSeq : phone.cloudSeq;
  }

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async {
    if (isDirect) {
      phone.directSeq = seq;
    } else {
      phone.cloudSeq = seq;
    }
    phone.directRail = isDirect;
  }

  @override
  Future<void> forget() async {}

  @override
  Future<void> refreshEndpoint({bool force = false}) async {}

  @override
  Future<Result<AdminStatus>> startLink() async {
    return const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 1));
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async {
    return const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 1));
  }
}

/// Fake direct rail that can switch between cloud and direct.
class TwoRoadRail implements AdminDirectRail, AdminAgeRail, AdminRestable {
  TwoRoadRail(this.phone, this.direct);

  /// The computer's age as the direct door answered it; null = unknown.
  @override
  int? computerAgeSec;

  int endRests = 0;

  @override
  void endRest() => endRests++;
  final PhoneRecord phone;
  final RoadServer direct;

  AdminRail next = AdminRail.cloud;
  AdminRail _rail = AdminRail.cloud;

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
          epoch: 1,
        )
      : null;

  @override
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  }) async {
    _rail = next;
    return next;
  }

  @override
  Future<bool> savedRailDiffers(AdminRail rail) async =>
      phone.directRail != (rail == AdminRail.direct);

  @override
  Future<void> reset() async {
    _rail = AdminRail.cloud;
  }

  @override
  Future<void> drop() async {
    _rail = AdminRail.cloud;
  }
}

/// Helper rig that wires everything together for tests.
class TwoRoadRig {
  final PhoneRecord phone = PhoneRecord();
  late final RoadServer cloud = RoadServer(phone, isDirect: false);
  late final RoadServer direct = RoadServer(phone, isDirect: true);
  final FakeAdminSnapshotStore store = FakeAdminSnapshotStore();

  late TwoRoadRail rail;
  late ProviderContainer container;
  late AdminPanelsController ctrl;
  DateTime now = DateTime.utc(2026, 1, 1, 12);

  void start() {
    rail = TwoRoadRail(phone, direct);
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(
          SwitchingAdminPanelsRepository(cloud, rail),
        ),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminSeenStoreProvider.overrideWithValue(
          FakeAdminSeenStore()
            ..saved = {
              'talk': <String>{},
              'questions': <String>{},
              'tasks': <String>{},
            },
        ),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    ctrl = container.read(adminPanelsProvider.notifier);
  }

  void restart({required AdminRail road}) {
    container.dispose();
    start();
    rail.next = road;
  }

  void dispose() => container.dispose();

  AdminPanelsState get state => container.read(adminPanelsProvider);

  List<String> ids() => [
    for (final i in state.snapshot.toJson()['items'] as List)
      (i as Map)['id'] as String,
  ];

  Future<void> open() =>
      ctrl.open('reason').timeout(const Duration(seconds: 5));

  Future<void> poll({
    AdminRail? road,
    Duration after = const Duration(seconds: 5),
  }) async {
    now = now.add(after);
    if (road != null) rail.next = road;
    await ctrl.refresh().timeout(const Duration(seconds: 5));
    await pumpEventQueue();
  }
}
