// test/features/admin_panels/application/admin_two_road_pass_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_two_road_rig.dart';
import 'admin_fakes.dart';

const five = Duration(seconds: 5);
const twoMin = Duration(minutes: 2);

Future<void> cloudFetchWhileDirectComesUp(TwoRoadRig rig) async {
  rig.phone.cloudSeq = 499;
  rig.phone.directSeq = 20;
  rig.cloud.rows.add(snapRow(100, 500, cursor: 5, items: [qItem('Q-cloud')]));
  rig.cloud.parkNextFetch();
  rig.ctrl.startBackground();
  await rig.cloud.reached.future.timeout(five);
  rig.rail.next = AdminRail.direct;
  final opened = rig.open();
  await pumpEventQueue();
  expect(
    rig.rail.rail,
    AdminRail.direct,
    reason: 'precondition: the road changed while the cloud fetch waited',
  );
  rig.cloud.release();
  await opened;
  await pumpEventQueue();
}

Future<void> cloudAndDirectSwapped(TwoRoadRig rig) async {
  rig.phone.cloudSeq = 5;
  rig.phone.directSeq = 899;
  rig.phone.directRail = true;
  rig.direct.rows.add(snapRow(7, 900, cursor: 5, items: [qItem('Q-direct')]));
  rig.rail.next = AdminRail.direct;
  rig.direct.parkNextFetch();
  rig.ctrl.startBackground();
  await rig.direct.reached.future.timeout(five);
  rig.rail.next = AdminRail.cloud;
  final opened = rig.open();
  await pumpEventQueue();
  expect(
    rig.rail.rail,
    AdminRail.cloud,
    reason: 'precondition: the road changed while the direct fetch waited',
  );
  rig.direct.release();
  await opened;
  await pumpEventQueue();
}

Future<void> directRowsAreAccepted(TwoRoadRig rig) async {
  // New rule: only a snapshot that arrives after the request counts, so it is the answer to it.
  rig.direct.snapshotOnResync = [
    snapRow(7, 21, snapId: 'd21', cursor: 10, items: [qItem('Q-21')]),
  ];
  await rig.poll(road: AdminRail.direct, after: twoMin);
  await rig.poll(); // the answer arrives with the next poll
  expect(rig.ids(), [
    'q:Q-21',
  ], reason: 'direct number 21 is new on the direct road');
  rig.direct.rows.add(
    snapRow(8, 500, snapId: 'd500', cursor: 20, items: [qItem('Q-500')]),
  );
  await rig.poll(after: twoMin);
  expect(rig.ids(), [
    'q:Q-500',
  ], reason: 'direct number 500 is new on the direct road');
  expect(rig.phone.directSeq, 500);
}

void main() {
  late TwoRoadRig rig;

  setUp(() {
    rig = TwoRoadRig()..start();
    addTearDown(rig.dispose);
  });

  test('cloud rows that arrive after the road changed are not saved as direct numbers', () async {
    await cloudFetchWhileDirectComesUp(rig);
    expect(rig.phone.directSeq, 20);
  });

  test('after it, direct rows 21 to 500 are accepted', () async {
    await cloudFetchWhileDirectComesUp(rig);
    await directRowsAreAccepted(rig);
  });

  test('after it and a restart, direct rows 21 to 500 are accepted', () async {
    await cloudFetchWhileDirectComesUp(rig);
    rig.restart(road: AdminRail.direct);
    await rig.open();
    await directRowsAreAccepted(rig);
  });

  test('direct rows that arrive after the road changed are not saved as cloud numbers', () async {
    await cloudAndDirectSwapped(rig);
    expect(rig.phone.cloudSeq, 5);
    // New rule: only a snapshot that arrives after the request counts, so it is the answer to it.
    rig.cloud.snapshotOnResync = [
      snapRow(100, 6, snapId: 'c6', cursor: 10, items: [qItem('Q-6')]),
    ];
    await rig.poll(road: AdminRail.cloud, after: twoMin);
    await rig.poll(); // the answer arrives with the next poll
    expect(rig.ids(), ['q:Q-6']);
  });

  test('guard: without a road change during the fetch each road keeps its own number', () async {
    rig.phone.cloudSeq = 499;
    rig.phone.directSeq = 20;
    rig.cloud.rows.add(snapRow(100, 500, cursor: 5, items: [qItem('Q-cloud')]));
    await rig.open();
    await rig.poll();
    expect(rig.phone.cloudSeq, 500);
    expect(rig.phone.directSeq, 20);
    await directRowsAreAccepted(rig);
    expect(rig.phone.cloudSeq, 500);
  });
}
