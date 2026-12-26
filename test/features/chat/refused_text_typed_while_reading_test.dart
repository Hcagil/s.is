import 'dart:async';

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
  Completer<void>? readGate;
  int? failSavesAfter;
  int saves = 0;

  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    if (readGate case final g?) await g.future;
    await Future<void>.value();
    final key = '$userId/$conversationId';
    final row = rows[key];
    return row == null ? null : StoredDraft(text: row.$1);
  }

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) async {
    await Future<void>.value();
    saves++;
    if (failSavesAfter != null && saves > failSavesAfter!) {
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
  for (final secondFails in [true, false]) {
    testWidgets(
      secondFails
          ? 'typed while the saved row is read, the second write fails: the refused text is not lost'
          : 'control: typed while the saved row is read, writes work: the refused text is kept',
      (WidgetTester t) async {
        final chat = HeldSendChat();
        final queue = MemorySendQueueStore();
        final store = _Drafts()..readGate = Completer<void>();

        store.rows['u1/c1'] = ('saved', null); // a row from an earlier run
        final c = await start(t, chat, queue, store);
        c
            .read(sendQueueProvider.notifier)
            .enqueue('c1', body: 'old', keepComposer: true);
        await hop(t);
        c.read(draftsProvider.notifier).setText('c1', 'typed');
        await hop(t); // member types while the row is read

        // Armed here: one more write lands, every later one fails.
        if (secondFails) store.failSavesAfter = store.saves + 1;
        chat.fail(0, const DeniedFailure());
        await hop(t); // the refused text waits for the saved row

        store.readGate!.complete();
        store.readGate = null;
        await wait(t);

        final chat2 = await restart(t, c, queue, store);
        final kept =
            '${store.rows['u1/c1']?.$1} ${[for (final a in chat2.asked) a.body]}';
        expect(kept, contains('old'), reason: 'the refused text is lost');
        await t.pump(const Duration(seconds: 6));
      },
    );
  }
}
