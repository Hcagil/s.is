import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_two_road_rig.dart';
import 'admin_fakes.dart';

/// Advance fake time and rig clock together.
void sec(
  FakeAsync a,
  TwoRoadRig rig,
  int n, {
  void Function(int second)? each,
}) {
  for (var i = 0; i < n; i++) {
    rig.now = rig.now.add(const Duration(seconds: 1));
    each?.call(i);
    a.elapse(const Duration(seconds: 1));
    a.flushMicrotasks();
  }
}

/// Create a rig with a cloud row and start polling.
TwoRoadRig cloudFirst(FakeAsync a) {
  final rig = TwoRoadRig()..start();
  rig.cloud.rows.add(snapRow(100, 1, cursor: 5, items: [qItem('Q-1')]));
  unawaited(rig.open());
  a.flushMicrotasks();
  rig.ctrl.setForeground(true);
  a.flushMicrotasks();
  sec(a, rig, 130);
  expect(rig.direct.resyncs, 0);
  expect(rig.ids(), ['q:Q-1']);
  return rig;
}

void main() {
  test('worst hour, every answer lost: stays well under 240', () {
    fakeAsync((a) {
      final rig = cloudFirst(a);
      rig.direct.resyncFailure = const NetworkFailure('x');
      rig.rail.next = AdminRail.direct;
      sec(a, rig, 3600);
      expect(
        rig.direct.resyncs,
        inInclusiveRange(120, 130),
        reason: 'measured 128',
      );
      rig.dispose();
    });
  });

  test('worst hour, the snapshot never comes: stays well under 240', () {
    fakeAsync((a) {
      final rig = cloudFirst(a);
      rig.rail.next = AdminRail.direct;
      sec(a, rig, 3600);
      expect(
        rig.direct.resyncs,
        inInclusiveRange(29, 31),
        reason: 'measured 30',
      );
      rig.dispose();
    });
  });

  test('nine lost answers then one success, repeated for an hour', () {
    fakeAsync((a) {
      final rig = cloudFirst(a);
      rig.rail.next = AdminRail.direct;
      sec(
        a,
        rig,
        3600,
        each: (_) {
          rig.direct.resyncFailure = rig.direct.resyncs % 10 == 9
              ? null
              : const NetworkFailure('x');
        },
      );
      expect(
        rig.direct.resyncs,
        inInclusiveRange(200, 239),
        reason: 'measured 220, 20 sends left of 240',
      );
      rig.dispose();
    });
  });
}
