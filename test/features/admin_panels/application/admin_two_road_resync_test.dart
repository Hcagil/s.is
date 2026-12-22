// test/features/admin_panels/application/admin_two_road_resync_test.dart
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
    rig.direct.snapshotOnResync = [
      snapRow(
        4,
        2,
        snapId: 'd1',
        cursor: 9,
        items: [qItem('Q-1'), qItem('Q-2'), qItem('Q-3')],
      ),
    ];
  }

  Future<void> directUpButResyncFails() async {
    await cloudFirst();
    rig.direct.resyncFailure = const NetworkFailure('x');
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    expect(rig.direct.resyncs, 1, reason: 'the road change asks once');
  }

  test('a failed resend request is asked again by the next poll until one succeeds', () async {
    await directUpButResyncFails();
    await rig.poll();
    expect(rig.direct.resyncs, 2, reason: 'second poll asks again');
    await rig.poll();
    expect(rig.direct.resyncs, 3, reason: 'third poll asks again');
    rig.direct.resyncFailure = null;
    await rig.poll();
    expect(rig.direct.resyncs, 4);
    await rig.poll();
    await rig.poll();
    expect(rig.direct.resyncs, 4, reason: 'one succeeded, no more requests');
  });

  test('while the resend request keeps failing 10 polls ask once each, then one try per 30 s', () async {
    await directUpButResyncFails();
    for (var i = 2; i <= 10; i++) {
      await rig.poll();
      expect(rig.direct.resyncs, i, reason: 'request $i');
    }
    for (var i = 1; i <= 12; i++) {
      await rig.poll();
      expect(rig.direct.resyncs, 10 + i ~/ 6, reason: 'slow poll $i');
    }
  });

  test('syncing ends and the panels are complete once a repeated request succeeded', () async {
    await directUpButResyncFails();
    rig.direct.resyncFailure = null;
    await rig.poll();
    await rig.poll();
    await rig.poll();
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-2', 'q:Q-3']));
    expect(rig.state.syncing, isFalse);
  });

  test(
    'a direct change is not shown on top of the old cloud snapshot',
    () async {
      await directUpButResyncFails();
      rig.direct.rows.add(deltaRow(3, 1, cursor: 8, items: [qItem('Q-3')]));
      await rig.poll();
      expect(
        rig.ids(),
        isNot(contains('q:Q-3')),
        reason: 'no direct snapshot has arrived yet, Q-2 is missing',
      );
    },
  );

  test(
    'guard: when the request succeeds at once it is sent once and syncing ends',
    () async {
      await cloudFirst();
      await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
      await rig.poll();
      await rig.poll();
      expect(rig.direct.resyncs, 1);
      expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-2', 'q:Q-3']));
      expect(rig.state.syncing, isFalse);
    },
  );
}
