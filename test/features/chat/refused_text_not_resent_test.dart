import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/draft_store.dart';

import '../../support/held_send_chat.dart';
import '../../support/memory_send_queue_store.dart';
import '../../support/video_fakes.dart';

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

class _Drafts implements DraftStore {
  final rows = <String, (String, String?)>{};
  int failSaves = 0;
  int failLoads = 0;
  bool failAllSaves = false;

  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    await Future<void>.value();
    if (failLoads > 0) {
      failLoads--;
      throw StateError('read');
    }
    final key = '$userId/$conversationId';
    final row = rows[key];
    return row != null ? StoredDraft(text: row.$1) : null;
  }

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) async {
    await Future<void>.value();
    if (failAllSaves) throw StateError('disk');
    if (failSaves > 0) {
      failSaves--;
      throw StateError('disk');
    }
    final key = '$userId/$conversationId';
    if (text.isEmpty && replyToId == null) {
      rows.remove(key);
    } else {
      rows[key] = (text, replyToId);
    }
  }
}

Future<void> hop(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump();
  }
}

Future<ProviderContainer> start(
  WidgetTester t,
  HeldSendChat chat,
  MemorySendQueueStore queue,
  DraftStore drafts,
) async {
  final c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(store: queue),
      chatRepositoryProvider.overrideWithValue(chat),
      sessionControllerProvider.overrideWith(_SignedIn.new),
      draftStoreProvider.overrideWithValue(drafts),
    ],
  );
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(sendQueueProvider, (_, _) {});
  await hop(t);
  await t.pump(const Duration(milliseconds: 1));
  expect(c.read(sessionControllerProvider).value, isA<Allowed>());
  return c;
}

Future<void> wait(WidgetTester t) async {
  await hop(t);
  await t.pump(const Duration(seconds: 1));
  await hop(t);
}

Future<void> refuse(
  WidgetTester t,
  ProviderContainer c,
  HeldSendChat chat, {
  void Function()? fault,
}) async {
  c.read(sendQueueProvider.notifier).enqueue('c1', body: 'old');
  await hop(t);
  fault?.call();
  chat.fail(0, const DeniedFailure());
  await wait(t);
  expect(chat.asked.first.body, 'old');
}

Future<HeldSendChat> restart(
  WidgetTester t,
  ProviderContainer c,
  MemorySendQueueStore queue,
  DraftStore drafts,
) async {
  c.dispose();
  await wait(t);
  final chat2 = HeldSendChat();
  await start(t, chat2, queue, drafts);
  await wait(t);
  return chat2;
}

void main() {
  testWidgets(
    'write failed once, then edited and emptied: the old text is not sent after a restart',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final queue = MemorySendQueueStore();
      final store = _Drafts();
      store.failSaves = 1;
      final c = await start(t, chat, queue, store);
      await refuse(t, c, chat);
      final d = c.read(draftsProvider.notifier);
      d.setText('c1', 'edited');
      await wait(t);
      d.setText('c1', '');
      await wait(t);
      final chat2 = await restart(t, c, queue, store);
      expect(
        [for (final a in chat2.asked) a.body],
        isEmpty,
        reason: 'the old text was sent again',
      );
      await t.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'first read failed once, then edited and emptied: the old text is not sent after a restart',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final queue = MemorySendQueueStore();
      final store = _Drafts();
      store.failLoads = 2; // the read at enqueue and the one at the refusal
      final c = await start(t, chat, queue, store);
      await refuse(t, c, chat);
      expect(store.failLoads, 0, reason: 'the fault was never hit');
      final d = c.read(draftsProvider.notifier);
      d.setText('c1', 'edited');
      await wait(t);
      d.setText('c1', '');
      await wait(t);
      final chat2 = await restart(t, c, queue, store);
      expect(
        [for (final a in chat2.asked) a.body],
        isEmpty,
        reason: 'the old text was sent again',
      );
      await t.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'write failed once, then edited and sent: only the edited text arrives',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final queue = MemorySendQueueStore();
      final store = _Drafts();
      store.failSaves = 1;
      final c = await start(t, chat, queue, store);
      await refuse(t, c, chat);
      final d = c.read(draftsProvider.notifier);
      d.setText('c1', 'edited');
      await wait(t);
      d.setText('c1', '');
      await wait(t);
      c.read(sendQueueProvider.notifier).enqueue('c1', body: 'edited');
      await hop(t);
      for (var i = 1; i < chat.asked.length; i++) {
        if (!chat.asked[i].answer.isCompleted) {
          chat.ok(i);
          await hop(t);
        }
      }
      await wait(t);
      expect([for (final a in chat.asked.skip(1)) a.body], ['edited']);
      final chat2 = await restart(t, c, queue, store);
      expect(
        [for (final a in chat2.asked) a.body],
        isEmpty,
        reason: 'the old text was sent again',
      );
      await t.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'control: no fault, edited and emptied: nothing is sent after a restart',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final queue = MemorySendQueueStore();
      final store = _Drafts();
      final c = await start(t, chat, queue, store);
      await refuse(t, c, chat);
      final d = c.read(draftsProvider.notifier);
      d.setText('c1', 'edited');
      await wait(t);
      d.setText('c1', '');
      await wait(t);
      final chat2 = await restart(t, c, queue, store);
      expect(
        [for (final a in chat2.asked) a.body],
        isEmpty,
        reason: 'the old text was sent again',
      );
      await t.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'every draft write fails: the refused text is tried once per app start, not endlessly',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final queue = MemorySendQueueStore();
      final store = _Drafts();
      store.failAllSaves = true;
      final c = await start(t, chat, queue, store);
      await refuse(t, c, chat);
      final chat2 = await restart(t, c, queue, store);
      expect(chat2.asked, hasLength(1));
      chat2.fail(0, const DeniedFailure());
      await wait(t);
      await t.pump(const Duration(seconds: 60));
      await hop(t);
      expect(chat2.asked, hasLength(1), reason: 'sent again without a restart');
      await t.pump(const Duration(seconds: 6));
    },
  );
}
