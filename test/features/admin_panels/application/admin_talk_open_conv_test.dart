import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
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
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5)],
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

  testWidgets('ok with conv returns true and sets talkOpenConv', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump(); // send happens
    await deliver([
      AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c-89'),
    ]);
    expect(await f, isTrue);
    expect(st().talkOpenConv, 'c-89');
    expect(st().answers.last.resultConv, 'c-89');
    expect(repo.sent.single['kind'], 'talk_about');
    expect(repo.sent.single['id'], 'Q-M-00012');
    await t.pump(
      adminTalkWait + const Duration(seconds: 1),
    ); // let the expiry timer end
  });

  testWidgets('ok without conv returns true and leaves talkOpenConv null', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump();
    await deliver([AdminAnswerResult(epoch: 1, upSeq: 1, ok: true)]);
    expect(await f, isTrue);
    expect(st().talkOpenConv, isNull);
    expect(st().answers.last.resultConv, isNull);
  });

  testWidgets('ok false returns false and leaves talkOpenConv null', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump();
    await deliver([failResult(1, 1, AdminAnswerCode.badRequest)]);
    expect(await f, isFalse);
    expect(st().talkOpenConv, isNull);
  });

  testWidgets('no result row within adminTalkWait returns false', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump(); // send
    await t.pump(const Duration(seconds: 31)); // > adminTalkWait
    expect(await f, isFalse);
    expect(st().talkOpenConv, isNull);
  });

  testWidgets('send failure returns false', (WidgetTester t) async {
    await prepare();
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump(); // send attempt
    expect(await f, isFalse);
    expect(repo.sent.length, 1);
    expect(st().talkOpenConv, isNull);
  });

  testWidgets('result for another send does not resolve the wait', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump(); // send
    await deliver([
      AdminAnswerResult(epoch: 1, upSeq: 2, ok: true, conv: 'c-99'),
    ]);
    await t.pump(const Duration(seconds: 31));
    expect(await f, isFalse);
    expect(st().talkOpenConv, isNull);
  });

  testWidgets('unopened talkOpenConv is cleared after adminTalkWait', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump();
    await deliver([
      AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c-89'),
    ]);
    expect(await f, isTrue);
    expect(st().talkOpenConv, 'c-89');
    await t.pump(const Duration(seconds: 31));
    expect(st().talkOpenConv, isNull);
  });

  testWidgets('clearTalkOpen clears talkOpenConv', (WidgetTester t) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump();
    await deliver([
      AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c-89'),
    ]);
    expect(await f, isTrue);
    expect(st().talkOpenConv, 'c-89');
    ctrl.clearTalkOpen();
    expect(st().talkOpenConv, isNull);
  });

  testWidgets('a result arriving after the timeout does not set talkOpenConv', (
    WidgetTester t,
  ) async {
    await prepare();
    final f = ctrl.talkAboutQuestion('Q-M-00012');
    await t.pump();
    await t.pump(const Duration(seconds: 31));
    expect(await f, isFalse);
    expect(st().talkOpenConv, isNull);
    await deliver([
      AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c-89'),
    ]);
    expect(st().talkOpenConv, isNull);
  });

  // NEW TEST 1
  testWidgets(
    'a slow ok row with conv before adminTalkWait still returns true',
    (WidgetTester t) async {
      await prepare();
      final f = ctrl.talkAboutQuestion('Q-M-00012');
      await t.pump(); // send
      await t.pump(const Duration(seconds: 10)); // delay before result
      await deliver([
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c-89'),
      ]);
      expect(await f, isTrue);
      expect(st().talkOpenConv, 'c-89');
      await t.pump(adminTalkWait + const Duration(seconds: 1)); // timer drain
    },
  );

  // NEW TEST 2
  testWidgets(
    'another send result first, then own ok row with conv, returns true with that conv',
    (WidgetTester t) async {
      await prepare();
      final f = ctrl.talkAboutQuestion('Q-M-00012');
      await t.pump(); // send
      await t.pump(const Duration(seconds: 2)); // early other result
      await deliver([
        AdminAnswerResult(epoch: 1, upSeq: 2, ok: true, conv: 'c-99'),
      ]);
      await t.pump(const Duration(seconds: 8)); // wait for own result
      await deliver([
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c-89'),
      ]);
      expect(await f, isTrue);
      expect(st().talkOpenConv, 'c-89');
      await t.pump(adminTalkWait + const Duration(seconds: 1)); // timer drain
    },
  );
}
