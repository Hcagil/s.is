import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/core/failure.dart';

import 'admin_fakes.dart';

void main() {
  late FakeAdminRepository repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late ProviderContainer c;
  late AdminPanelsController ctrl;

  AdminPanelsState st() => c.read(adminPanelsProvider);

  int nextId = 2;

  setUp(() {
    nextId = 2;
    repo = FakeAdminRepository();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore();
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  Future<void> prepare() async {
    final thatItem = AdminItem(
      id: 'c:c3',
      kind: 'talk',
      seq: 1,
      removed: false,
      fields: {
        'id': 'c3',
        'topic': 'T',
        'at': 1000,
        'unread': false,
        'waiting': 0,
        'conv': true,
      },
    );
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [thatItem]),
      ],
    ];
    await ctrl.open('reason');
    await ctrl.refresh();
    expect(st().hasSnapshot, isTrue);
  }

  Future<void> deliver(
    List<AdminAnswerResult> r, {
    int? seq,
    int epoch = 1,
  }) async {
    final id = nextId++;
    repo.fetchQueue = [
      [deltaRow(id, seq ?? id, cursor: 5 + id, results: r, epoch: epoch)],
    ];
    await ctrl.refresh();
  }

  testWidgets('sends the conv_rename note', (WidgetTester t) async {
    await prepare();
    final f = ctrl.renameConversation('c3', 'New name');
    await t.pump(); // send happens
    await deliver([okResult(1, 1)]);
    final r = await f;
    expect(r.failure, isNull);
    expect(r.refused, isNull);
    final sent = repo.sent.single;
    expect(sent.keys.toSet(), {'answer_id', 'kind', 'conv', 'title'});
    expect(sent['kind'], 'conv_rename');
    expect(sent['conv'], 'c3');
    expect(sent['title'], 'New name');
    await t.pump(
      adminTalkWait + const Duration(seconds: 1),
    ); // let the expiry timer end
  });

  testWidgets('send failure returns the failure', (WidgetTester t) async {
    await prepare();
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    final f = ctrl.renameConversation('c3', 'New name');
    await t.pump(); // send attempt
    final r = await f;
    expect(r.failure, isNotNull);
    expect(r.refused, isNull);
  });

  testWidgets('refusal conv_missing', (WidgetTester t) async {
    await prepare();
    final f = ctrl.renameConversation('c3', 'New name');
    await t.pump(); // send
    await deliver([failResult(1, 1, AdminAnswerCode.convMissing)]);
    final r = await f;
    expect(r.refused, AdminAnswerCode.convMissing);
    expect(r.failure, isNull);
    await t.pump(adminTalkWait + const Duration(seconds: 1)); // timer drain
  });

  testWidgets('other refusal', (WidgetTester t) async {
    await prepare();
    final f = ctrl.renameConversation('c3', 'New name');
    await t.pump(); // send
    await deliver([failResult(1, 1, AdminAnswerCode.notOpen)]);
    final r = await f;
    expect(r.refused, AdminAnswerCode.notOpen);
    expect(r.failure, isNull);
    await t.pump(adminTalkWait + const Duration(seconds: 1)); // timer drain
  });

  testWidgets('ok: nothing returned', (WidgetTester t) async {
    await prepare();
    final f = ctrl.renameConversation('c3', 'New name');
    await t.pump(); // send
    await deliver([okResult(1, 1)]);
    final r = await f;
    expect(r.refused, isNull);
    expect(r.failure, isNull);
    await t.pump(adminTalkWait + const Duration(seconds: 1)); // timer drain
  });

  testWidgets('no result in time: nothing returned', (WidgetTester t) async {
    await prepare();
    final f = ctrl.renameConversation('c3', 'New name');
    await t.pump(); // send
    await t.pump(const Duration(seconds: 31)); // > adminTalkWait
    final r = await f;
    expect(r.refused, isNull);
    expect(r.failure, isNull);
  });
}
