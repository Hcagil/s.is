import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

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

/// Dashboard item used in switch tests
final AdminItem dashboardItem = AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {
    'working': [],
    'sessions': [],
    'focus': {'mode': 'normal'},
    'eco': {'mode': 'off'},
  },
);

AdminItem dashWith(Map<String, Object?> f) => AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {'working': [], 'sessions': [], ...f},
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

  Future<void> loadDelta(
    List<AdminItem> items, {
    List<AdminAnswerResult>? results,
  }) async {
    repo.fetchQueue = [
      [
        deltaRow(
          2,
          2,
          cursor: 6,
          items: items,
          results: results ?? const <AdminAnswerResult>[],
        ),
      ],
    ];
    await ctrl.refresh();
  }

  Future<void> deltaAt(
    int id,
    int cursor,
    List<AdminItem> items, {
    List<AdminAnswerResult> results = const [],
  }) async {
    repo.fetchQueue = [
      [deltaRow(id, id, cursor: cursor, items: items, results: results)],
    ];
    await ctrl.refresh();
  }

  test('Done: optimistic set to true', () async {
    await loadSnapshot([convItem('c1'), convItem('c2'), convItem('c3')]);
    final res = await ctrl.setConversationDone('c2', true);
    expect(res, null);
    final last = repo.sent.last;
    expect(last['kind'], 'done');
    expect(last['conv'], 'c2');
    expect(last['done'], true);
    expect(last.containsKey('answer_id'), true);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c2')),
      true,
    );
    expect(st().talkOrder.map((c) => c.id).toList(), ['c1', 'c3']);
    expect(st().doneList.map((c) => c.id).toList(), ['c2']);
  });

  test('Reopen: optimistic set to false', () async {
    await loadSnapshot([convItem('c1', doneAt: 500)]);
    expect(st().doneList.map((c) => c.id).toList(), ['c1']);
    expect(st().talkOrder.map((c) => c.id).toList(), []);
    final res = await ctrl.setConversationDone('c1', false);
    expect(res, null);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      false,
    );
    expect(st().talkOrder.map((c) => c.id).toList(), ['c1']);
  });

  test('pinned+Done: pinned stays first', () async {
    await loadSnapshot([
      convItem('c1', pinnedAt: 100, doneAt: 500),
      convItem('c2'),
    ]);
    expect(st().talkOrder.map((c) => c.id).toList(), ['c2']);
    expect(st().doneList.map((c) => c.id).toList(), ['c1']);
  });

  test('pinned first, plain next, Done never in talkOrder', () async {
    await loadSnapshot([
      convItem('c1'),
      convItem('c2', pinnedAt: 100),
      convItem('c3', doneAt: 5),
    ]);
    expect(st().talkOrder.map((c) => c.id).toList(), ['c2', 'c1']);
  });

  test('Done send failure', () async {
    await loadSnapshot([convItem('c1')]);
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    final res = await ctrl.setConversationDone('c1', true);
    expect(res, isNotNull);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      false,
    );
    expect(st().doneList.map((c) => c.id).toList(), []);
  });

  test('Done rejected by computer', () async {
    await loadSnapshot([convItem('c1')]);
    final res = await ctrl.setConversationDone('c1', true);
    expect(res, null);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      true,
    );
    await loadDelta(
      [],
      results: [AdminAnswerResult(epoch: 1, upSeq: 1, ok: false)],
    );
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      false,
    );
  });

  test('Done confirmed by feed', () async {
    await loadSnapshot([convItem('c1')]);
    await ctrl.setConversationDone('c1', true);
    await deltaAt(2, 6, [convItem('c1', doneAt: 500)]);
    await deltaAt(3, 7, [convItem('c1', doneAt: 0)]);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      false,
    );
  });

  test('Done confirmed by conversation gone', () async {
    await loadSnapshot([convItem('c1')]);
    await ctrl.setConversationDone('c1', true);
    await deltaAt(2, 6, [
      AdminItem(
        id: 'c:c1',
        kind: 'talk',
        seq: 2,
        removed: true,
        fields: const {},
      ),
    ]);
    await deltaAt(3, 7, [convItem('c1')]);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      false,
    );
  });

  test('old feed: no done_at', () async {
    await loadSnapshot([convItem('c1'), convItem('c2')]);
    expect(st().doneList.map((c) => c.id).toList(), []);
    expect(st().talkOrder.map((c) => c.id).toList(), ['c1', 'c2']);
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c1')),
      false,
    );
    expect(
      st().isDone(st().snapshot.conversations.firstWhere((c) => c.id == 'c2')),
      false,
    );
  });

  test('switch eco: optimistic set to true', () async {
    await loadSnapshot([dashboardItem]);
    final res = await ctrl.setSwitch('eco', true);
    expect(res, null);
    final last = repo.sent.last;
    expect(last['kind'], 'switch');
    expect(last['switch'], 'eco');
    expect(last['on'], true);
    expect(last.containsKey('answer_id'), true);
    expect(st().switchOn('eco', false), true);
  });

  test('switch failure', () async {
    await loadSnapshot([dashboardItem]);
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    final res = await ctrl.setSwitch('eco', true);
    expect(res, isNotNull);
    expect(st().switchOn('eco', false), false);
  });

  test('switch rejected by computer', () async {
    await loadSnapshot([dashboardItem]);
    await ctrl.setSwitch('eco', true);
    await loadDelta(
      [],
      results: [AdminAnswerResult(epoch: 1, upSeq: 1, ok: false)],
    );
    expect(st().switchOn('eco', false), false);
  });

  test('switch confirmed by feed', () async {
    await loadSnapshot([dashboardItem]);
    await ctrl.setSwitch('eco', true);
    await deltaAt(2, 6, [
      dashWith({
        'eco': {'mode': 'on'},
        'focus': {'mode': 'normal'},
      }),
    ]);
    await deltaAt(3, 7, [
      dashWith({
        'eco': {'mode': 'off'},
        'focus': {'mode': 'normal'},
      }),
    ]);
    expect(st().switchOn('eco', false), false);
  });

  test('ultra not confirmed by mode focus', () async {
    await loadSnapshot([dashboardItem]);
    await ctrl.setSwitch('ultra', true);
    await deltaAt(2, 6, [
      dashWith({
        'focus': {'mode': 'focus'},
      }),
    ]);
    expect(st().switchOn('ultra', false), true);
    await deltaAt(3, 7, [
      dashWith({
        'focus': {'mode': 'ultra'},
      }),
    ]);
    await deltaAt(4, 8, [
      dashWith({
        'focus': {'mode': 'normal'},
      }),
    ]);
    expect(st().switchOn('ultra', false), false);
  });

  test('focus switch off sends on:false', () async {
    await loadSnapshot([
      dashWith({
        'focus': {'mode': 'focus'},
      }),
    ]);
    final res = await ctrl.setSwitch('focus', false);
    expect(res, null);
    final last = repo.sent.last;
    expect(last['kind'], 'switch');
    expect(last['switch'], 'focus');
    expect(last['on'], false);
    expect(st().switchOn('focus', true), false);
  });
}
