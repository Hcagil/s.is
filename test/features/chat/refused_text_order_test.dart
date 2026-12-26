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
    'two refused texts and a saved one stand in the box in order a, b, typed, and stay after a kill',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final queue = MemorySendQueueStore();
      final store = _Drafts()..rows['u1/c1'] = ('typed', null);
      final c = await start(t, chat, queue, store);
      final q = c.read(sendQueueProvider.notifier);
      q.enqueue('c1', body: 'a', keepComposer: true);
      q.enqueue('c1', body: 'b', keepComposer: true);
      await hop(t);
      chat.fail(0, const DeniedFailure());
      await hop(t);
      chat.fail(1, const DeniedFailure());
      await wait(t);
      expect(
        c.read(draftsProvider.notifier).draftFor('c1').text,
        'a\nb\ntyped',
      );
      expect(store.rows['u1/c1']?.$1, 'a\nb\ntyped');
      expect(
        queue.saved,
        isEmpty,
        reason: 'the queue still holds a refused text',
      );
      final chat2 = await restart(t, c, queue, store);
      expect(chat2.asked, isEmpty, reason: 'a refused text was sent again');
      expect(store.rows['u1/c1']?.$1, 'a\nb\ntyped');
      await t.pump(const Duration(seconds: 6));
    },
  );
}
