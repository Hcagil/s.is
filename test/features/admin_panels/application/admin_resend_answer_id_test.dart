import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import 'admin_fakes.dart';

void main() {
  late FakeAdminRepository repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late ProviderContainer c;
  late AdminPanelsController ctrl;
  late DateTime now;

  AdminPanelsState st() => c.read(adminPanelsProvider);

  int nextId = 2;

  setUp(() {
    nextId = 2;
    repo = FakeAdminRepository();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore();
    now = DateTime.utc(2026, 1, 1, 12);
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminClockProvider.overrideWithValue(() => now),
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

  AdminAnswer last() => st().answers.last;

  List<Map<String, Object?>> msgs() =>
      repo.sent.where((m) => m['kind'] != 'resync').toList();

  String idOf(Map m) => m['answer_id'] as String;

  void fail() => repo.sendResult = Err(NetworkFailure('x'));

  void work() => repo.sendResult = null;

  group('resend answer id', () {
    test(
      'a question answer sent again after a failure gets a new id',
      () async {
        await prepare();
        expect(msgs(), isEmpty);
        fail();
        await ctrl.answerQuestion('Q-1', 'a');
        work();
        await ctrl.answerQuestion('Q-1', 'a');
        expect(msgs().length, 2);
        expect(idOf(msgs()[0]), isNot(idOf(msgs()[1])));
      },
    );

    test('every repeated send gets a new id', () async {
      await prepare();
      expect(msgs(), isEmpty);
      fail();
      await ctrl.answerQuestion('Q-1', 'a');
      await ctrl.answerQuestion('Q-1', 'a');
      work();
      await ctrl.answerQuestion('Q-1', 'a');
      expect(msgs().length, 3);
      final ids = msgs().map(idOf).toSet();
      expect(ids.length, 3);
    });

    test('another answer to the question gets a new id', () async {
      await prepare();
      expect(msgs(), isEmpty);
      fail();
      await ctrl.answerQuestion('Q-1', 'a');
      work();
      await ctrl.answerQuestion('Q-1', 'b');
      expect(msgs().length, 2);
      expect(idOf(msgs()[0]), isNot(idOf(msgs()[1])));
    });

    test('a task decision sent again after a failure gets a new id', () async {
      await prepare();
      expect(msgs(), isEmpty);
      fail();
      await ctrl.decideTask('T-1', go: true);
      work();
      await ctrl.decideTask('T-1', go: true);
      expect(msgs().length, 2);
      expect(idOf(msgs()[0]), isNot(idOf(msgs()[1])));
    });

    test('the opposite task decision gets a new id', () async {
      await prepare();
      expect(msgs(), isEmpty);
      fail();
      await ctrl.decideTask('T-1', go: true);
      work();
      await ctrl.decideTask('T-1', go: false);
      expect(msgs().length, 2);
      expect(idOf(msgs()[0]), isNot(idOf(msgs()[1])));
    });

    test(
      'A fails, then B, then A again: three ids and the last message is A',
      () async {
        await prepare();
        expect(msgs(), isEmpty);
        fail();
        await ctrl.answerQuestion('Q-1', 'a');
        work();
        await ctrl.answerQuestion('Q-1', 'b');
        await ctrl.answerQuestion('Q-1', 'a');
        expect(msgs().length, 3);
        Map<String, Object?> body(Map<String, Object?> m) =>
            {...m}..remove('answer_id');
        expect(
          body(msgs()[2]),
          body(msgs()[0]),
          reason: 'the last message is A',
        );
        expect(body(msgs()[1]), isNot(body(msgs()[0])));
        expect(msgs().map(idOf).toSet(), hasLength(3));
      },
    );

    test('go fails, then no-go, then go again: three ids', () async {
      await prepare();
      expect(msgs(), isEmpty);
      fail();
      await ctrl.decideTask('T-1', go: true);
      await ctrl.decideTask('T-1', go: false);
      await ctrl.decideTask('T-1', go: true);
      expect(msgs().length, 3);
      expect(msgs().map(idOf).toSet(), hasLength(3));
    });

    test(
      'a new Talk message with the same text gets a new id and both are sent',
      () async {
        await prepare();
        expect(msgs(), isEmpty);
        fail();
        await ctrl.sendTalk('ok', conv: 'c:1');
        work();
        await ctrl.sendTalk('ok', conv: 'c:1');
        await ctrl.sendTalk('ok', conv: 'c:1');
        expect(msgs().length, 3);
        final texts = msgs().map((m) => m['text']).toList();
        expect(texts, everyElement('ok'));
        final ids = msgs().map(idOf).toSet();
        expect(ids.length, 3);
      },
    );

    test('Retry of a failed Talk message keeps its id', () async {
      await prepare();
      expect(msgs(), isEmpty);
      work();
      await ctrl.sendTalk('hello', conv: 'c:1');
      await deliver([
        failResult(last().epoch, last().upSeq, AdminAnswerCode.notOpen),
      ]);
      final old = last();
      expect(await ctrl.retryAnswer(old), isNull);
      expect(msgs().length, 2);
      expect(idOf(msgs()[0]), idOf(msgs()[1]));
    });

    test('Retry after a failed Retry still keeps the id', () async {
      await prepare();
      expect(msgs(), isEmpty);
      work();
      await ctrl.sendTalk('hello', conv: 'c:1');
      await deliver([
        failResult(last().epoch, last().upSeq, AdminAnswerCode.notOpen),
      ]);
      final first = last();
      fail();
      expect(await ctrl.retryAnswer(first), isA<NetworkFailure>());
      work();
      expect(await ctrl.retryAnswer(last()), isNull);
      expect(msgs().length, 3);
      final ids = msgs().map(idOf).toSet();
      expect(ids.length, 1);
    });
  });
}
