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

/// Helper that records the seconds at which resyncs grow.
List<int> run(
  FakeAsync a,
  TwoRoadRig rig,
  int n, {
  void Function(int second)? each,
}) {
  final times = <int>[];
  sec(
    a,
    rig,
    n,
    each: (i) {
      each?.call(i);
      while (times.length < rig.direct.resyncs) {
        times.add(i);
      }
    },
  );
  // add any requests made in the last second
  if (rig.direct.resyncs > times.length) {
    times.add(n);
  }
  return times;
}

/// Highest number of entries in any window of [window] seconds.
int most(List<int> times, int window) {
  if (times.isEmpty) return 0;
  var best = 0;
  for (var t in times) {
    var count = times.where((x) => x >= t && x < t + window).length;
    if (count > best) best = count;
  }
  return best;
}

/// Longest gap between neighbouring entries, optionally bounded.
int longestGap(List<int> times, {int from = 0, int? to}) {
  final filtered =
      times.where((t) => t >= from && (to == null || t < to)).toList()..sort();
  if (filtered.length < 2) return 0;
  var maxGap = 0;
  for (var i = 1; i < filtered.length; i++) {
    final gap = filtered[i] - filtered[i - 1];
    if (gap > maxGap) maxGap = gap;
  }
  return maxGap;
}

void main() {
  test(
    'every answer lost: 30 in 15 minutes, 120 in an hour, longest pause',
    () {
      fakeAsync((a) {
        final rig = cloudFirst(a);
        rig.direct.resyncFailure = const NetworkFailure('x');
        rig.rail.next = AdminRail.direct;
        final t = run(a, rig, 7200);
        expect(most(t, 900), 30);
        expect(most(t, 3600), lessThanOrEqualTo(120));
        expect(t.length, greaterThan(200), reason: 'the app keeps asking');
        expect(longestGap(t), 260);
        rig.dispose();
      });
    },
  );

  test('the snapshot never comes: stays far under the limit', () {
    fakeAsync((a) {
      final rig = cloudFirst(a);
      rig.rail.next = AdminRail.direct;
      final t = run(a, rig, 3600);
      expect(t.length, inInclusiveRange(29, 31));
      rig.dispose();
    });
  });

  test('nine lost answers then one success: 30 in 15 minutes, 120 in an hour, longest pause', () {
    fakeAsync((a) {
      final rig = cloudFirst(a);
      rig.rail.next = AdminRail.direct;
      final t = run(
        a,
        rig,
        7200,
        each: (_) {
          rig.direct.resyncFailure = rig.direct.resyncs % 10 == 9
              ? null
              : const NetworkFailure('x');
        },
      );
      expect(most(t, 900), 30);
      expect(most(t, 3600), lessThanOrEqualTo(120));
      expect(t.length, greaterThan(200), reason: 'the app keeps asking');
      expect(longestGap(t), 530);
      rig.dispose();
    });
  });

  test(
    'the owner sends every 19 s: his sends all go, the app stops before 180',
    () {
      fakeAsync((a) {
        final rig = cloudFirst(a);
        rig.rail.next = AdminRail.direct;
        final own = <int>[];
        final t = run(
          a,
          rig,
          7200,
          each: (i) {
            rig.direct.resyncFailure = rig.direct.resyncs % 10 == 9
                ? null
                : const NetworkFailure('x');
            if (i < 3600 && i % 19 == 0) {
              own.add(i);
              unawaited(rig.ctrl.answerQuestion('Q-1', 'a'));
            }
          },
        );
        expect(
          rig.state.answers.length,
          own.length,
          reason: 'no own send was held',
        );
        for (var x in t) {
          final before =
              own.where((o) => o > x - 3600 && o < x).length +
              t.where((o) => o > x - 3600 && o < x).length;
          expect(before, lessThan(180), reason: 'automatic request at $x');
        }
        expect(longestGap(t, to: 1800), 634, reason: 'the first half hour');
        expect(
          t.where((x) => x > 3600 + 600),
          isNotEmpty,
          reason: 'the app asks again after the owner stops',
        );
        expect(longestGap(t), 2574, reason: 'the 180 are used up');
        expect(
          t.firstWhere((x) => x >= 3600),
          3600 + 912,
          reason: 'seconds from his last send to the next request',
        );
        rig.dispose();
      });
    },
  );
}
