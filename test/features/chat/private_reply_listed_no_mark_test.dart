import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_reply.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/stays_private_rig.dart';
import '../../support/wait_for.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

// The phone keeps a list of private chats ('sis.private_chats'). A private
// Reply for a LISTED chat without a mark: the mark (year 9999) is written
// BEFORE the reply is queued; if that fails nothing is sent and the text goes
// back to the typing box with a notice, as a refused text does.
const replyId = 'a0000000-0000-4000-8000-000000000001';

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

/// The mark kept in the real store file.
class DiskMark extends Mark {
  DiskMark(DriftMessageStore s)
    : codes = DriftSecurityCodeStore(
        store: s,
        sessions: OlmKeyEngine(),
        pickleKey: _PickleKey(),
      ),
      super(private: false);
  final DriftSecurityCodeStore codes;
  int writes = 0;
  void Function()? onMark;
  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    onMark?.call();
    writes++;
    if (failWrites) throw StateError('store busy');
    await codes.markHeld(conversationId, at);
  }

  @override
  Future<DateTime?> heldSince(String conversationId) =>
      codes.heldSince(conversationId);
}

Future<(Rig, DiskMark)> start({
  required String list,
  String chat = 'c1',
  void Function(Rig)? answer,
  bool markFails = false,
  void Function(Rig)? onMark,
}) async {
  final h = await StoreHarness.create();
  final store = h.open(owner: me.userId, key: await h.newKey());
  addTearDown(store.close);
  await store.upsertAll([
    Message(
      id: 'p1',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'hi',
      createdAt: at(1),
    ),
  ]);
  SharedPreferences.setMockInitialValues({'sis.private_chats': list});
  final mark = DiskMark(store)..failWrites = markFails;
  expect(await mark.heldSince('c1'), isNull, reason: 'setup: no mark');
  final intake = Intake()
    ..waiting.add(
      PendingReply(
        id: replyId,
        conversationId: chat,
        userId: 'u1',
        text: 'on my way',
      ),
    );
  late final Rig a;
  mark.onMark = () => onMark?.call(a);
  a = Rig(
    mark: mark,
    answer: answer,
    intake: intake,
    extra: [messageStoreProvider.overrideWithValue(store)],
  );
  await a.c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  await waitFor(
    () =>
        a.plain.isNotEmpty ||
        a.enc.sends.isNotEmpty ||
        a.draft(chat) == 'on my way',
    () => 'neither sent nor handed back: queued ${a.queued(chat)}',
  );
  await pumpEventQueue();
  return (a, mark);
}

void main() {
  for (final (name, answer) in plainAnswers) {
    test(
      'listed, no mark, $name: nothing plain, the mark is written first',
      () async {
        final queuedAtMark = <List<String>>[];
        final (a, mark) = await start(
          list: '["c1"]',
          answer: answer,
          onMark: (a) => queuedAtMark.add(a.queued('c1')),
        );
        expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
        expect(a.enc.sends, isEmpty);
        expect(a.queued('c1'), isEmpty);
        expect(a.draft('c1'), 'on my way');
        expect(a.notice('c1'), isNotNull);
        expect((await mark.heldSince('c1'))?.year, 9999, reason: 'the mark');
        expect(queuedAtMark, isNotEmpty);
        expect(
          queuedAtMark.first,
          isEmpty,
          reason: 'the mark comes before the queue',
        );
      },
    );

    test(
      'listed, the mark cannot be written, $name: nothing sent, the text is kept',
      () async {
        final (a, mark) = await start(
          list: '["c1"]',
          answer: answer,
          markFails: true,
        );
        expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
        expect(a.enc.sends, isEmpty);
        expect(a.draft('c1'), 'on my way');
        expect(a.notice('c1'), isNotNull);
        expect(mark.writes, greaterThan(0));
      },
    );

    test('control: not listed, $name: goes plain as today', () async {
      final (a, mark) = await start(list: '["other"]', answer: answer);
      expect(a.chat.sent.single.body, 'on my way');
      expect(a.enc.sends, isEmpty);
      expect(await mark.heldSince('c1'), isNull);
    });
  }

  for (final ids in [
    <String>[],
    ['*', 'other'],
  ]) {
    test('control: a group without a mark, list $ids: sent normally', () async {
      final (a, mark) = await start(list: jsonEncode(ids), chat: 'g1');
      expect(a.chat.sent.single.conversationId, 'g1');
      expect(a.chat.sent.single.body, 'on my way');
      expect(a.enc.sends, isEmpty);
      expect(await mark.heldSince('g1'), isNull);
    });
  }

  test(
    'listed, no mark, the partner has keys: sent locked and marked',
    () async {
      final (a, mark) = await start(list: '["c1"]');
      expect(a.plain, isEmpty);
      expect(a.enc.sends, hasLength(1));
      expect((await mark.heldSince('c1'))?.year, 9999);
    },
  );

  test('listed, the mark cannot be written, the partner has keys: nothing sent at all', () async {
    final (a, _) = await start(list: '["c1"]', markFails: true);
    expect(a.plain, isEmpty);
    expect(a.enc.sends, isEmpty);
    expect(a.draft('c1'), 'on my way');
  });
}
