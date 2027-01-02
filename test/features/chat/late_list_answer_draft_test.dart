import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';

import '../../support/fakes.dart';
import '../../support/peer_key_fakes.dart';
import '../../support/video_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const bob = Member(userId: 'u2', displayName: 'Bob');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

ProviderContainer scope(ChatFake chat, DraftStore drafts) =>
    ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        draftStoreProvider.overrideWithValue(drafts),
        messageStoreProvider.overrideWithValue(MemoryMessageStore()),
        authRepositoryProvider.overrideWithValue(CheckingAuth(session: true)),
      ],
    );

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

class _Drafts implements DraftStore {
  final rows = <String, String>{};

  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    final text = rows[conversationId];
    return text == null ? null : StoredDraft(text: text);
  }

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) async {
    if (text.isEmpty) {
      rows.remove(conversationId);
    } else {
      rows[conversationId] = text;
    }
  }
}

class _Chat extends ChatFake {
  bool hold = false;
  final asks = <Completer<Result<List<Conversation>>>>[];

  @override
  Future<Result<List<Conversation>>> conversations() {
    if (!hold) return super.conversations();
    final c = Completer<Result<List<Conversation>>>();
    asks.add(c);
    return c.future;
  }
}

final c1 = Conversation(
  id: 'c1',
  other: bob,
  lastMessage: 'hi',
  lastMessageAt: DateTime.utc(2026, 9, 22, 12),
  lastSenderId: 'u2',
);

Future<void> run({
  required bool lateFirst,
  required String older,
  required String newer,
}) async {
  final chat = _Chat();
  final drafts = _Drafts();
  final c = scope(chat, drafts);
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(conversationListProvider, (_, _) {});
  c.listen(draftsProvider, (_, _) {});
  await settle(); // first list: empty

  await c.read(sessionControllerProvider.future); // signed in first
  await c.read(conversationListProvider.future); // first list loaded
  await settle(); // after first list loaded
  chat.hold = true;
  final list = c.read(conversationListProvider.notifier);
  Future<void> load(String how) => switch (how) {
    'refresh' => list.refresh(),
    'quiet' => list.reloadQuietly(),
    _ => list.catchUp(),
  };
  unawaited(load(older));
  await settle(); // asked before c1 existed
  unawaited(load(newer));
  await settle(); // asked after c1 exists

  expect(chat.asks, hasLength(2), reason: 'two list reads must be in flight');

  if (!lateFirst) {
    chat.asks[0].complete(const Ok(<Conversation>[]));
    await settle();
  }

  chat.asks[1].complete(Ok([c1]));
  await settle();
  expect(c.read(conversationListProvider).requireValue.map((x) => x.id), [
    'c1',
  ], reason: 'setup: the newer answer shows c1');

  c.read(draftsProvider.notifier).setText('c1', 'keep me');
  await Future<void>.delayed(const Duration(milliseconds: 700));

  expect(drafts.rows['c1'], 'keep me', reason: 'setup: the draft is saved');

  if (lateFirst) {
    chat.asks[0].complete(const Ok(<Conversation>[]));
    await Future<void>.delayed(const Duration(milliseconds: 700));
  }

  expect(
    c.read(draftsProvider.notifier).draftFor('c1').text,
    'keep me',
    reason: 'the box lost the text',
  );
  expect(drafts.rows['c1'], 'keep me', reason: 'the saved text was removed');
}

void main() {
  for (final newerFails in [true, false]) {
    test(
      newerFails
          ? 'a newer load fails, then an older one succeeds: its list shows'
          : 'control: a newer load that succeeded still wins',
      () async {
        final chat = _Chat();
        final c = scope(chat, _Drafts());
        c.listen(sessionControllerProvider, (_, _) {});
        c.listen(conversationListProvider, (_, _) {});
        await settle();
        await c.read(sessionControllerProvider.future); // signed in first
        await c.read(conversationListProvider.future); // first list loaded
        await settle(); // after first list loaded
        chat.hold = true;
        final list = c.read(conversationListProvider.notifier);
        unawaited(list.refresh()); // older
        await settle();
        unawaited(list.reloadQuietly()); // newer
        await settle();
        expect(chat.asks, hasLength(2));
        chat.asks[1].complete(
          newerFails
              ? const Err(NetworkFailure('offline', retryable: true))
              : const Ok(<Conversation>[]),
        );
        await settle();
        chat.asks[0].complete(Ok([c1]));
        await settle();
        expect(
          c.read(conversationListProvider).value?.map((x) => x.id).toList(),
          newerFails ? ['c1'] : <String>[],
          reason: newerFails
              ? 'the only good answer was thrown away'
              : 'the outdated answer is shown',
        );
      },
    );
  }
  for (final lateFirst in [false, true]) {
    test(
      lateFirst
          ? 'an older list answer arriving late is not shown'
          : 'control: in order, the chat the server dropped is gone',
      () async {
        final chat = _Chat();
        final c = scope(chat, _Drafts());
        c.listen(sessionControllerProvider, (_, _) {});
        c.listen(conversationListProvider, (_, _) {});
        await settle();
        await c.read(sessionControllerProvider.future); // signed in first
        await c.read(conversationListProvider.future); // first list loaded
        await settle(); // after first list loaded
        chat.hold = true;
        final list = c.read(conversationListProvider.notifier);
        unawaited(list.refresh()); // asked while c1 still existed
        await settle();
        unawaited(list.reloadQuietly()); // asked after the server dropped c1
        await settle();
        expect(chat.asks, hasLength(2));
        if (!lateFirst) {
          chat.asks[0].complete(Ok([c1]));
          await settle();
        }
        chat.asks[1].complete(const Ok(<Conversation>[]));
        await settle();
        if (lateFirst) {
          chat.asks[0].complete(Ok([c1]));
          await settle();
        }
        expect(
          c.read(conversationListProvider).requireValue.map((x) => x.id),
          isEmpty,
          reason: 'the outdated answer is shown',
        );
      },
    );
  }
  for (final (older, newer) in [
    ('refresh', 'quiet'),
    ('quiet', 'refresh'),
    ('refresh', 'refresh'),
    ('quiet', 'quiet'),
  ]) {
    test('control: in order, $older then $newer', () async {
      await run(lateFirst: false, older: older, newer: newer);
    });
    test('late older answer keeps the draft, $older then $newer', () async {
      await run(lateFirst: true, older: older, newer: newer);
    });
  }
}
