import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';

import '../../../support/admin_door_rig.dart';
import 'admin_fakes.dart';

/// Recorded at 8d9e054a with this same function.
final oldSends = <int>[
  0,
  for (var s = 4; s <= 44; s += 5) s,
  for (var s = 74; s < 600; s += 30) s,
];
const oldCounts = <String, int>{
  'admin_view_state': 271,
  'admin_view_endpoint': 1,
  'admin_view_fetch': 121,
  'admin_view_send': 28,
};

/// Runs the broken line scenario for the given number of seconds and
/// returns the list of seconds when a request was sent and the call counts.
({List<int> sends, Map<String, int> counts}) broken(int seconds) {
  late List<int> sends;
  late Map<String, int> counts;
  fakeAsync((a) {
    final rig = DoorRig();
    unawaited(rig.saveKeys());
    a.flushMicrotasks();
    late AdminKeys keys;
    unawaited(rig.store.load().then((k) => keys = k!));
    a.flushMicrotasks();
    unawaited(rig.store.save(keys.copyWith(clearEndpoint: true)));
    a.flushMicrotasks();

    rig.cloudHttp.endpointRow = null;
    rig.cloudHttp.failing.add('admin_view_send');

    var now = DateTime.utc(2026, 1, 1, 12);
    final c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(rig.repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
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
    c.listen(adminPanelsProvider, (_, _) {});
    final ctrl = c.read(adminPanelsProvider.notifier);
    unawaited(ctrl.open('r'));
    a.flushMicrotasks();
    ctrl.setForeground(true);

    sends = <int>[];
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      rig.nowSec++;
      a.elapse(const Duration(seconds: 1));
      while (sends.length < rig.cloudHttp.count('admin_view_send')) {
        sends.add(i);
      }
    }

    counts = <String, int>{};
    for (final name in rig.cloudHttp.calls) {
      counts[name] = (counts[name] ?? 0) + 1;
    }

    expect(rig.doorHttp.calls, isEmpty, reason: 'no direct road');
    c.dispose();
  });
  return (sends: sends, counts: counts);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  test('broken line: the first 30 requests come at the same seconds as in the version before', () {
    expect(broken(600).sends, oldSends);
  });

  test(
    'broken line: the other requests of the first 10 minutes are the same',
    () {
      expect(broken(600).counts, oldCounts);
    },
  );

  test('broken line: never more than 30 resend requests in 15 minutes', () {
    final s = broken(3600).sends;
    for (final t in s) {
      expect(
        s.where((x) => x >= t && x < t + 900).length,
        lessThanOrEqualTo(30),
        reason: 'from second $t',
      );
    }
    expect(s.length, greaterThan(60), reason: 'it keeps asking');
  });
}
