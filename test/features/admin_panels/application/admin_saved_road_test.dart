// test/features/admin_panels/application/admin_saved_road_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';

import '../../../support/admin_two_road_rig.dart';
import 'admin_fakes.dart';

class DroppingStore extends FakeAdminSnapshotStore {
  bool drop = false;

  /// Runs between the first status question of an opening and its refresh.
  void Function()? onLoad;

  @override
  Future<AdminSavedSnapshot?> load() async {
    onLoad?.call();
    return super.load();
  }

  @override
  Future<void> save(AdminSavedSnapshot saved) async {
    if (!drop) await super.save(saved);
  }
}

class SavedRoadRig extends TwoRoadRig {
  final DroppingStore dropping = DroppingStore();
  @override
  FakeAdminSnapshotStore get store => dropping;
}

void main() {
  late SavedRoadRig rig;

  setUp(() {
    rig = SavedRoadRig()..start();
    addTearDown(rig.dispose);
  });

  Future<void> cloudFirst() async {
    rig.cloud.rows.add(snapRow(100, 1, cursor: 5, items: [qItem('Q-1')]));
    await rig.open();
    await rig.poll();
    expect(rig.ids(), ['q:Q-1']);
  }

  AdminSnapshot snap(List<String> q) => AdminSnapshot.full(
    [for (final id in q) qItem(id)],
    cursor: 4,
    truncated: false,
  );

  test('the save of the new road fails, then a lock: the rows of the new road are read from the start', () async {
    await cloudFirst();
    expect(rig.dropping.saved!.lastId, 100, reason: 'setup');
    rig.dropping.drop = true;
    rig.direct.resyncFailure = const NetworkFailure('x');
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    rig.direct.rows.add(deltaRow(1, 1, cursor: 8, items: [qItem('Q-2')]));
    await rig.poll();
    expect(rig.dropping.saved!.lastId, 100, reason: 'setup: the save failed');
    rig.dropping.drop = false;
    rig.direct.resyncFailure = null;
    rig.direct.fetchCalls.clear();
    final asked = rig.direct.resyncs;
    rig.direct.snapshotOnResync = [
      snapRow(
        2,
        2,
        snapId: 'd1',
        cursor: 9,
        items: [qItem('Q-2'), qItem('Q-3')],
      ),
    ];
    rig.ctrl.lock();
    await rig.open();
    await rig.poll(after: const Duration(minutes: 2));
    await rig.poll();
    expect(
      rig.direct.fetchCalls.first,
      lessThan(1),
      reason: '100 is a cloud row id',
    );
    expect(rig.direct.resyncs, greaterThan(asked));
    expect(rig.ids(), unorderedEquals(['q:Q-2', 'q:Q-3']));
  });

  test('the save of the new road fails, then a restart: the rows of the new road are read from the start', () async {
    await cloudFirst();
    expect(rig.dropping.saved!.lastId, 100, reason: 'setup');
    rig.dropping.drop = true;
    rig.direct.resyncFailure = const NetworkFailure('x');
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    rig.direct.rows.add(deltaRow(1, 1, cursor: 8, items: [qItem('Q-2')]));
    await rig.poll();
    expect(rig.dropping.saved!.lastId, 100, reason: 'setup: the save failed');
    rig.dropping.drop = false;
    rig.direct.resyncFailure = null;
    rig.direct.fetchCalls.clear();
    final asked = rig.direct.resyncs;
    rig.direct.snapshotOnResync = [
      snapRow(
        2,
        2,
        snapId: 'd1',
        cursor: 9,
        items: [qItem('Q-2'), qItem('Q-3')],
      ),
    ];
    rig.restart(road: AdminRail.direct);
    await rig.open();
    await rig.poll(after: const Duration(minutes: 2));
    await rig.poll();
    expect(
      rig.direct.fetchCalls.first,
      lessThan(1),
      reason: '100 is a cloud row id',
    );
    expect(rig.direct.resyncs, greaterThan(asked));
    expect(rig.ids(), unorderedEquals(['q:Q-2', 'q:Q-3']));
  });

  test('a position saved by the installed version goes on by the cloud and loses no row', () async {
    rig.dropping.saved = AdminSavedSnapshot(
      epoch: 1,
      lastId: 100,
      snapshot: snap(['Q-1']),
    );
    rig.phone.cloudSeq = 1;
    rig.cloud.rows.addAll([
      deltaRow(101, 2, cursor: 6, items: [qItem('Q-2')]),
      deltaRow(102, 3, cursor: 7, items: [qItem('Q-3')]),
    ]);
    await rig.open();
    await rig.poll();
    expect(rig.cloud.fetchCalls.first, 100);
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-2', 'q:Q-3']));
  });

  test(
    'a position saved by the installed version is not used on the direct road',
    () async {
      rig.dropping.saved = AdminSavedSnapshot(
        epoch: 1,
        lastId: 100,
        snapshot: snap(['Q-1']),
      );
      rig.phone.cloudSeq = 1;
      rig.rail.next = AdminRail.direct;
      rig.direct.snapshotOnResync = [
        snapRow(
          2,
          1,
          snapId: 'd1',
          cursor: 9,
          items: [qItem('Q-2'), qItem('Q-3')],
        ),
      ];
      await rig.open();
      await rig.poll();
      await rig.poll();
      expect(rig.direct.fetchCalls.first, lessThan(1));
      expect(rig.ids(), unorderedEquals(['q:Q-2', 'q:Q-3']));
    },
  );

  test('the road changes between the opening and the first refresh: no row is skipped', () async {
    await cloudFirst();
    rig.restart(road: AdminRail.cloud);
    // The status itself reports no change: a direct number was saved last.
    rig.phone.directRail = true;
    rig.direct.snapshotOnResync = [
      snapRow(
        2,
        1,
        snapId: 'd1',
        cursor: 9,
        items: [qItem('Q-2'), qItem('Q-3')],
      ),
    ];
    rig.rail.next = AdminRail.cloud;
    rig.dropping.onLoad = () => rig.rail.next = AdminRail.direct;
    await rig.open();
    await rig.poll(after: const Duration(minutes: 2));
    await rig.poll();
    expect(
      rig.direct.fetchCalls.first,
      lessThan(1),
      reason: 'the saved position is of the cloud road',
    );
    expect(rig.ids(), unorderedEquals(['q:Q-2', 'q:Q-3']));
  });
}
