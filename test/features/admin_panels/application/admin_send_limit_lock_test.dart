// test/features/admin_panels/application/admin_send_limit_lock_test.dart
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

  Future<void> thirty() async {
    await cloudFirst();
    rig.direct.resyncFailure = const NetworkFailure('x');
    await rig.poll(road: AdminRail.direct, after: const Duration(minutes: 2));
    for (var i = 0; i < 40 && rig.direct.resyncs < 30; i++) {
      await rig.poll(
        after: Duration(seconds: rig.direct.resyncs < 10 ? 5 : 30),
      );
    }
    expect(rig.direct.resyncs, 30, reason: 'setup: the 30 are used');
  }

  test('the 31st automatic request is held', () async {
    await thirty();
    await rig.poll(after: const Duration(seconds: 30));
    await rig.poll(after: const Duration(seconds: 30));
    expect(rig.direct.resyncs, 30);
  });

  test('the count survives a lock', () async {
    await thirty();
    rig.ctrl.lock();
    await rig.open();
    await rig.poll(after: const Duration(seconds: 30));
    await rig.poll(after: const Duration(seconds: 30));
    expect(rig.direct.resyncs, 30);
  });

  test(
    'the own message goes out while the automatic requests are held',
    () async {
      await thirty();
      await rig.poll(after: const Duration(seconds: 30));
      await rig.ctrl.answerQuestion('Q-1', 'a');
      expect(rig.direct.sent, hasLength(1));
      expect(rig.direct.resyncs, 30);
    },
  );

  test('after 15 minutes the app asks again', () async {
    await thirty();
    await rig.poll(after: const Duration(minutes: 15, seconds: 1));
    expect(rig.direct.resyncs, 31);
  });
}
