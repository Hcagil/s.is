import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'admin_fakes.dart';

/// Helper to create a conversation item
AdminItem convItem(String id, {int pinnedAt = 0, int doneAt = 0}) => AdminItem(
  id: 'c:$id',
  kind: 'talk',
  seq: 1,
  removed: false,
  fields: {
    'id': id,
    'topic': 'T',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    if (pinnedAt > 0) 'pinned_at': pinnedAt,
    if (doneAt > 0) 'done_at': doneAt,
  },
);

void main() {
  late FakeAdminRepository repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late FakeAdminSeenStore seenStore;
  late ProviderContainer c;
  late AdminPanelsController ctrl;
  late DateTime now;

  AdminPanelsState st() => c.read(adminPanelsProvider);

  setUp(() {
    repo = FakeAdminRepository();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore();
    seenStore = FakeAdminSeenStore()
      ..saved = {
        'talk': <String>{},
        'questions': <String>{},
        'tasks': <String>{},
      };
    now = DateTime.utc(2026, 1, 1, 12);
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminSeenStoreProvider.overrideWithValue(seenStore),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  Future<void> loadSnapshot(List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
    await ctrl.open('reason');
    await ctrl.refresh();
  }

  // D1: ordered by doneAt newest first
  test('Done list ordered by newest doneAt first', () async {
    await loadSnapshot([
      convItem('c1', doneAt: 500),
      convItem('c2', doneAt: 900),
      convItem('c3', doneAt: 700),
    ]);
    expect(st().doneList.map((c) => c.id).toList(), ['c2', 'c3', 'c1']);
  });

  // D1b: input order does not matter
  test('Done list order does not depend on input order', () async {
    await loadSnapshot([
      convItem('c3', doneAt: 700),
      convItem('c1', doneAt: 500),
      convItem('c2', doneAt: 900),
    ]);
    expect(st().doneList.map((c) => c.id).toList(), ['c2', 'c3', 'c1']);
  });

  // D2: non-Done conversations excluded
  test('Done list excludes non-Done conversations', () async {
    await loadSnapshot([
      convItem('c1', doneAt: 500),
      convItem('c2', doneAt: 900),
      convItem('c3', doneAt: 700),
      convItem('c4'), // no done_at
    ]);
    expect(st().doneList.map((c) => c.id).toList(), ['c2', 'c3', 'c1']);
  });

  // D3: optimistic local Done appears first
  test('Local optimistic Done conversation goes first', () async {
    await loadSnapshot([
      convItem('c1', doneAt: 500),
      convItem('c2', doneAt: 900),
      convItem('c3', doneAt: 700),
      convItem('c4'), // not yet confirmed, doneAt 0
    ]);
    await ctrl.setConversationDone('c4', true);
    expect(st().doneList.map((c) => c.id).toList(), ['c4', 'c2', 'c3', 'c1']);
  });

  // D4: local reopen removes from done list
  test('Local reopen removes conversation from done list', () async {
    await loadSnapshot([
      convItem('c1', doneAt: 500),
      convItem('c2', doneAt: 900),
      convItem('c3', doneAt: 700),
    ]);
    await ctrl.setConversationDone('c2', false);
    expect(st().doneList.map((c) => c.id).toList(), ['c3', 'c1']);
  });
}
