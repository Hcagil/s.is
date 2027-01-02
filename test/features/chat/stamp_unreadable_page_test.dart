// stamp_unreadable_page_test.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/auth/application/session_controller.dart';

import '../../support/store_spy.dart';
import 'stale_page_controller_test.dart' hide main;

Future<List<String>> saved(App a) async => [
  for (final m in await a.store.newest('c1')) m.id,
];

List<String> onScreen(App b) => [for (final m in b.shown()) m.id];

class _Stamp extends SpyStore {
  _Stamp(super.inner);
  bool broken = false;
  int failed = 0;

  @override
  Future<DeleteStamp> deleteStamp() async {
    if (broken) {
      failed++;
      throw const StoreWriteException();
    }
    return super.deleteStamp();
  }
}

void main() {
  test('the delete stamp cannot be read: the page is shown, not saved, no error, and the next read saves it', () async {
    final a = await start();
    a.c.dispose();
    a.chat.history['c1'] = [
      Message(
        id: 'p1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'from server',
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    ];
    final spy = _Stamp(a.store)..broken = true;
    final b = App(a.store, a.chat, spy);
    await b.c.read(sessionControllerProvider.future);
    b.c.read(openConversationProvider.notifier).open('c1');
    b.c.listen(messagesProvider, (_, _) {});
    await until('shown', () => onScreen(b).contains('p1'));
    await until('stamp asked', () => spy.failed > 0);
    expect(await saved(a), isEmpty, reason: 'saved without a stamp');
    expect(b.c.read(messagesProvider).hasError, isFalse, reason: 'error box');
    spy.broken = false;
    b.c.invalidate(messagesProvider);
    await until(
      'saved by the next read',
      () async => (await saved(a)).contains('p1'),
    );
  });

  test(
    'a new live message after the chat was deleted shows and is saved',
    () async {
      final a = await start();
      a.c.dispose();
      a.chat.history['c1'] = [
        Message(
          id: 'p1',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'from server',
          createdAt: DateTime.utc(2026, 1, 1),
        ),
      ];
      final b = App(a.store, a.chat, SpyStore(a.store));
      await b.c.read(sessionControllerProvider.future);
      b.c.read(openConversationProvider.notifier).open('c1');
      b.c.listen(messagesProvider, (_, _) {});
      await until('saved', () async => (await saved(a)).contains('p1'));
      await a.store.deleteConversation('c1');
      a.chat.history['c1'] = [];
      final live = Message(
        id: 'n1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'new live',
        createdAt: DateTime.utc(2026, 1, 2),
      );
      a.chat.history['c1'] = [live];
      a.chat.deliver(live);
      await until('shown', () => onScreen(b).contains('n1'));
      await until('saved', () async => (await saved(a)).contains('n1'));
      expect(await saved(a), ['n1']);
    },
  );
}
