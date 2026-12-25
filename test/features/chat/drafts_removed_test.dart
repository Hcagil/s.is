import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/application/chat_selection_controller.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/group_controller.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/group_member.dart';

import '../../support/chat_delete_fakes.dart';
import '../../support/fakes.dart';
import '../../support/group_settings_fakes.dart';
import '../../support/peer_key_fakes.dart';
import '../../support/video_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const bob = Member(userId: 'u2', displayName: 'Bob Stone');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

final t0 = DateTime.utc(2026, 10, 7, 12);
final d1 = Conversation(id: 'd1', other: bob, lastMessageAt: t0);
final d2 = Conversation(
  id: 'd2',
  other: const Member(userId: 'u3', displayName: 'Cem'),
  lastMessageAt: t0.subtract(const Duration(minutes: 1)),
);
final g1 = Conversation(
  id: 'g1',
  title: 'Trip',
  lastMessageAt: t0.subtract(const Duration(minutes: 2)),
);
final admin = Conversation(
  id: 'ga',
  title: 'Club',
  isAdmin: true,
  lastMessageAt: t0.subtract(const Duration(minutes: 3)),
);

typedef W = ({
  ProviderContainer c,
  ChatFake chat,
  ChatDeleteFake del,
  GroupSettingsFake groups,
});

Future<void> hop(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump();
  }
}

Future<W> start(
  WidgetTester t,
  List<Conversation> rows, {
  required Drafts store,
}) async {
  final chat = ChatFake(self: me.userId)..conversationsResult = Ok(rows);
  for (final r in rows.where((r) => r.isGroup && !r.hasLeft)) {
    chat.groupRosters[r.id] = [
      GroupMember(member: me, isAdmin: r.isAdmin),
      const GroupMember(member: bob, isAdmin: false),
    ];
  }
  final del = ChatDeleteFake(chat: chat);
  final groups = GroupSettingsFake();
  final c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(),
      chatRepositoryProvider.overrideWithValue(chat),
      sessionControllerProvider.overrideWith(_SignedIn.new),
      chatDeleteRepositoryProvider.overrideWithValue(del),
      groupSettingsRepositoryProvider.overrideWithValue(groups),
      draftStoreProvider.overrideWithValue(store),
      messageStoreProvider.overrideWithValue(MemoryMessageStore()),
    ],
  );
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(conversationListProvider, (_, _) {});
  c.listen(chatDeleteProvider, (_, _) {});
  c.listen(chatSelectionProvider, (_, _) {});
  c.listen(draftsProvider, (_, _) {});
  c.listen(sendQueueProvider, (_, _) {});
  await hop(t);
  await t.pump(const Duration(milliseconds: 1));
  await hop(t);
  expect(ids(c), [for (final r in rows) r.id], reason: 'list not loaded');
  return (c: c, chat: chat, del: del, groups: groups);
}

List<String> ids(ProviderContainer c) => [
  for (final x in c.read(conversationListProvider).value ?? const []) x.id,
];

class Drafts implements DraftStore {
  final rows = <String, String>{};

  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    await Future<void>.value();
    return rows[conversationId] == null
        ? null
        : StoredDraft(text: rows[conversationId]!);
  }

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) async {
    await Future<void>.value();
    if (text.isEmpty && replyToId == null) {
      rows.remove(conversationId);
    } else {
      rows[conversationId] = text;
    }
  }
}

Future<void> type(WidgetTester t, W w, Drafts s, String id) async {
  w.c.read(draftsProvider.notifier).setText(id, 'half $id');
  await t.pump(const Duration(milliseconds: 700));
  await hop(t);
  expect(s.rows[id], 'half $id', reason: 'setup: saved');
}

void gone(W w, Drafts s, String id) {
  expect(s.rows.keys, isNot(contains(id)), reason: '$id still on the phone');
  expect(
    w.c.read(draftsProvider.notifier).draftFor(id).text,
    isEmpty,
    reason: '$id still in the box',
  );
}

Future<void> wait(WidgetTester t) async {
  await t.pump(const Duration(seconds: 7));
  await hop(t);
}

void main() {
  group('drafts removed', () {
    testWidgets('the box emptied', (t) async {
      final s = Drafts();
      final w = await start(t, [d1], store: s);
      await type(t, w, s, 'd1');
      w.c.read(draftsProvider.notifier).setText('d1', '');
      await t.pump(const Duration(milliseconds: 700));
      await hop(t);
      gone(w, s, 'd1');
      await wait(t);
    });

    testWidgets('sent', (t) async {
      final s = Drafts();
      final w = await start(t, [d1], store: s);
      await type(t, w, s, 'd1');
      w.c.read(sendQueueProvider.notifier).enqueue('d1', body: 'half d1');
      await hop(t);
      gone(w, s, 'd1');
      await wait(t);
    });

    testWidgets('chat delete undone keeps the text', (t) async {
      final s = Drafts();
      final w = await start(t, [d2], store: s);
      await type(t, w, s, 'd2');
      w.c.read(chatDeleteProvider.notifier).start([d2]);
      await t.pump(const Duration(seconds: 3));
      w.c.read(chatDeleteProvider.notifier).undo();
      await wait(t);
      expect(s.rows['d2'], 'half d2');
      expect(w.c.read(draftsProvider.notifier).draftFor('d2').text, 'half d2');
    });

    testWidgets('chat deleted', (t) async {
      final s = Drafts();
      final w = await start(t, [d1, d2], store: s);
      await type(t, w, s, 'd1');
      await type(t, w, s, 'd2');
      w.c.read(chatDeleteProvider.notifier).start([d2]);
      await wait(t);
      gone(w, s, 'd2');
      expect(s.rows['d1'], 'half d1');
    });

    testWidgets('group left', (t) async {
      final s = Drafts();
      final w = await start(t, [g1, d1], store: s);
      await type(t, w, s, 'g1');
      await type(t, w, s, 'd1');
      unawaited(w.c.read(groupControllerProvider).leave('g1'));
      await wait(t);
      gone(w, s, 'g1');
      expect(s.rows['d1'], 'half d1');
    });

    testWidgets('group closed', (t) async {
      final s = Drafts();
      final w = await start(t, [admin, d1], store: s);
      await type(t, w, s, 'ga');
      await type(t, w, s, 'd1');
      unawaited(w.c.read(groupControllerProvider).closeGroup('ga'));
      await wait(t);
      gone(w, s, 'ga');
      expect(s.rows['d1'], 'half d1');
    });

    testWidgets('a chat the server dropped (removed from it)', (t) async {
      final s = Drafts();
      final w = await start(t, [g1, d1], store: s);
      await type(t, w, s, 'g1');
      await type(t, w, s, 'd1');
      w.chat.conversationsResult = Ok([d1, d2, admin]);
      unawaited(w.c.read(conversationListProvider.notifier).refresh());
      await wait(t);
      gone(w, s, 'g1');
      expect(s.rows['d1'], 'half d1');
    });
  });
}
