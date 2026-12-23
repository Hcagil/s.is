// test/features/admin_panels/application/admin_two_road_position_test.dart
import 'package:flutter_test/flutter_test.dart';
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
    expect(rig.phone.cloudSeq, 1);
  }

  Future<void> upDownUp() async {
    await cloudFirst();
    await rig.poll(
      road: AdminRail.direct,
      after: const Duration(minutes: 2),
    ); // direct up, its server holds nothing yet
    expect(rig.phone.directSeq, 0);
    rig.cloud.rows.add(deltaRow(200, 2, cursor: 6, items: [qItem('Q-2')]));
    await rig.poll(road: AdminRail.cloud, after: const Duration(minutes: 2));
    expect(rig.phone.cloudSeq, 2);
    // New rule: only a snapshot that arrives after the request counts, so it is the answer to it.
    rig.direct.snapshotOnResync = [
      snapRow(
        3,
        1,
        snapId: 'd1',
        cursor: 7,
        items: [qItem('Q-1'), qItem('Q-2'), qItem('Q-3')],
      ),
    ];
    rig.direct.fetchCalls.clear();
  }

  test('direct up again: the first direct fetch does not start from a cloud row id', () async {
    await upDownUp();
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    expect(rig.direct.fetchCalls, isNotEmpty);
    expect(
      rig.direct.fetchCalls.first,
      lessThan(3),
      reason: 'the direct road has given no row yet; 200 is a cloud row id',
    );
  });

  test(
    'direct up again: a full resend is asked for on the direct road',
    () async {
      await upDownUp();
      final before = rig.direct.resyncs;
      await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
      expect(rig.direct.resyncs, before + 1);
    },
  );

  test('direct up again: direct rows with lower ids than the last cloud row reach the panels', () async {
    await upDownUp();
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    await rig.poll(); // the answer arrives with the next poll
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-2', 'q:Q-3']));
    expect(rig.phone.directSeq, 1);
  });

  test('guard: the first time the direct road comes up its low row ids are shown and the next poll goes on from them', () async {
    await cloudFirst();
    // New rule: only a snapshot that arrives after the request counts, so it is the answer to it.
    rig.direct.snapshotOnResync = [
      snapRow(
        3,
        1,
        snapId: 'd1',
        cursor: 7,
        items: [qItem('Q-1'), qItem('Q-2'), qItem('Q-3')],
      ),
    ];
    rig.direct.fetchCalls.clear();
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    expect(rig.direct.fetchCalls.first, lessThan(3));
    await rig.poll(); // the answer arrives with the next poll
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-2', 'q:Q-3']));
    final asked = rig.direct.resyncs;
    rig.direct.fetchCalls.clear();
    await rig.poll(after: const Duration(minutes: 2));
    expect(rig.direct.fetchCalls.first, 3);
    expect(rig.direct.resyncs, asked);
  });

  test('a snapshot that was on the road before the request does not end the wait, the next one does', () async {
    await cloudFirst();
    rig.direct.rows.add(
      snapRow(
        3,
        1,
        snapId: 'd1',
        cursor: 7,
        items: [qItem('Q-1'), qItem('Q-2')],
      ),
    );
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    expect(rig.direct.resyncs, 1);
    await rig.poll();
    expect(rig.state.syncing, isTrue, reason: 'the old snapshot is no answer');
    expect(rig.ids(), ['q:Q-1'], reason: 'the phone keeps what it has');
    rig.direct.rows.add(
      snapRow(
        4,
        2,
        snapId: 'd2',
        cursor: 8,
        items: [qItem('Q-1'), qItem('Q-3')],
      ),
    );
    await rig.poll();
    expect(rig.state.syncing, isFalse);
    expect(rig.ids(), unorderedEquals(['q:Q-1', 'q:Q-3']));
    expect(rig.direct.resyncs, 1);
  });
}
