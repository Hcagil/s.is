import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'admin_fakes.dart';

class HoldingRepo extends FakeAdminRepository {
  Completer<void>? hold;
  @override
  Future<int> lastDownSeq(int epoch) async {
    await hold?.future;
    return super.lastDownSeq(epoch);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late HoldingRepo repo;

  setUp(() {
    repo = HoldingRepo();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  AdminItem dash(int seq) => AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: seq,
    removed: false,
    fields: {'stale': false, 'working': [], 'sessions': []},
  );

  test('a tap starts no second round while rows are being applied', () async {
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash(1)]),
      ],
    ];
    container.listen(adminPanelsProvider, (_, _) {});
    final notifier = container.read(adminPanelsProvider.notifier);
    await notifier.open('r');
    await notifier.refresh();
    expect(container.read(adminPanelsProvider).hasSnapshot, isTrue);

    repo.fetchQueue = [
      [
        snapRow(2, 2, cursor: 6, items: [dash(2)]),
      ],
    ];
    final hold = Completer<void>();
    repo.hold = hold;
    final first = notifier.refresh();
    await Future<void>.delayed(Duration.zero);
    final n = repo.fetchCalls.length;
    final tap = notifier.reconnect();
    await Future<void>.delayed(Duration.zero);
    expect(
      repo.fetchCalls.length,
      n,
      reason: 'no second round beside the applying one',
    );
    hold.complete();
    await first;
    await tap;
  });
}
