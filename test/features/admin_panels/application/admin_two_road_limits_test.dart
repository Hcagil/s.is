// test/features/admin_panels/application/admin_two_road_limits_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_two_road_rig.dart';
import 'admin_fakes.dart';

void main() {
  late TwoRoadRig rig;

  setUp(() {
    rig = TwoRoadRig()..start();
    addTearDown(rig.dispose);
  });

  Future<void> cloudFirst() async {
    rig.cloud.rows.add(snapRow(100, 1, cursor: 5, items: [qItem('Q-1')]));
    await rig.open();
    await rig.poll();
    expect(rig.ids(), ['q:Q-1']);
  }

  Future<void> tenFailures() async {
    await cloudFirst();
    rig.direct.resyncFailure = const NetworkFailure('x');
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    for (var i = 0; i < 9; i++) {
      await rig.poll();
    }
    expect(rig.direct.resyncs, 10, reason: 'setup: ten failures');
  }

  test('after 10 failures in a row the 11th try waits 30 s', () async {
    await tenFailures();
    await rig.poll(after: const Duration(seconds: 29));
    expect(rig.direct.resyncs, 10);
    await rig.poll(after: const Duration(seconds: 1));
    expect(rig.direct.resyncs, 11);
    await rig.poll(after: const Duration(seconds: 29));
    expect(rig.direct.resyncs, 11);
    await rig.poll(after: const Duration(seconds: 1));
    expect(rig.direct.resyncs, 12);
  });

  test('a success resets the failure count', () async {
    await tenFailures();
    rig.direct.resyncFailure = null;
    await rig.poll(after: const Duration(seconds: 30));
    expect(rig.direct.resyncs, 11); // success, no snapshot
    rig.direct.resyncFailure = const NetworkFailure('x');
    await rig.poll(after: const Duration(minutes: 2));
    expect(rig.direct.resyncs, 12);
    await rig.poll();
    expect(rig.direct.resyncs, 13, reason: 'the count started again');
    await rig.poll();
    expect(rig.direct.resyncs, 14);
  });

  test('a road change resets the failure count', () async {
    await tenFailures();
    await rig.poll(road: AdminRail.cloud);
    expect(rig.direct.resyncs, 10);
    await rig.poll(road: AdminRail.direct);
    expect(rig.direct.resyncs, 11);
    await rig.poll();
    expect(rig.direct.resyncs, 12, reason: 'the count started again');
    await rig.poll();
    expect(rig.direct.resyncs, 13);
  });

  test('a snapshot that never comes is asked for again after 2 minutes, not before', () async {
    await cloudFirst();
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    expect(rig.direct.resyncs, 1);
    expect(rig.state.syncing, isTrue);
    await rig.poll();
    expect(rig.direct.resyncs, 1);
    await rig.poll(after: const Duration(seconds: 114));
    expect(rig.direct.resyncs, 1);
    await rig.poll(after: const Duration(seconds: 1));
    expect(rig.direct.resyncs, 2);
    await rig.poll(after: const Duration(seconds: 119));
    expect(rig.direct.resyncs, 2);
    await rig.poll(after: const Duration(seconds: 1));
    expect(rig.direct.resyncs, 3);
  });

  test('the repeated request stops when the snapshot arrives', () async {
    await cloudFirst();
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    rig.direct.rows.add(
      snapRow(
        4,
        1,
        snapId: 'd1',
        cursor: 9,
        items: [qItem('Q-1'), qItem('Q-2')],
      ),
    );
    await rig.poll();
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-2']));
    expect(rig.state.syncing, isFalse);
    await rig.poll(after: const Duration(minutes: 2));
    await rig.poll(after: const Duration(minutes: 2));
    await rig.poll(after: const Duration(minutes: 2));
    expect(rig.direct.resyncs, 1);
  });

  test('direct changes stay held after a lock and after a restart until the snapshot arrives', () async {
    await cloudFirst();
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    rig.direct.rows.add(deltaRow(3, 1, cursor: 8, items: [qItem('Q-3')]));
    await rig.poll();
    expect(rig.ids(), ['q:Q-1']);
    rig.ctrl.lock();
    rig.direct.rows.add(deltaRow(4, 2, cursor: 9, items: [qItem('Q-4')]));
    await rig.open();
    await rig.poll();
    expect(rig.ids(), ['q:Q-1'], reason: 'after a lock');
    rig.restart(road: AdminRail.direct);
    rig.direct.rows.add(deltaRow(5, 3, cursor: 10, items: [qItem('Q-5')]));
    await rig.open();
    await rig.poll();
    expect(rig.ids(), ['q:Q-1'], reason: 'after a restart');
    final before = rig.direct.resyncs;
    await rig.poll(after: const Duration(minutes: 2));
    expect(rig.direct.resyncs, greaterThan(before), reason: 'still asks');
    rig.direct.rows.add(
      snapRow(
        6,
        4,
        snapId: 'd1',
        cursor: 20,
        items: [qItem('Q-1'), qItem('Q-3'), qItem('Q-4'), qItem('Q-5')],
      ),
    );
    await rig.poll();
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-3', 'q:Q-4', 'q:Q-5']));
  });
}
