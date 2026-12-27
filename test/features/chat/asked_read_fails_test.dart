import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/store_spy.dart';
import 'stale_page_controller_test.dart' hide main;

class _NoIds extends SpyStore {
  _NoIds(super.inner);
  int asks = 0;
  @override
  Future<Set<String>> messageIds(String conversationId) async {
    asks++;
    throw StateError('the read failed');
  }
}

void openChat(App a, String conv) {
  a.c.read(openConversationProvider.notifier).open(conv);
  a.c.listen(messagesProvider, (_, _) {});
}

void main() {
  test('when the ids cannot be read, a page deletes nothing', () async {
    final a = await start();
    a.chat.history['c1'] = [
      Message(
        id: 'old1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'earlier',
        createdAt: DateTime.utc(2026),
      ),
    ];
    openChat(a, 'c1');
    await until(
      'old1 is stored',
      () async => (await select(
        a.store,
        "SELECT id FROM messages WHERE id = 'old1'",
      )).isNotEmpty,
    );
    await quiet();
    a.c.dispose();

    a.chat.history['c1'] = [];
    final spy = _NoIds(a.store);
    final b = App(a.store, a.chat, spy);
    await quiet();
    openChat(b, 'c1');
    await quiet();
    await quiet();

    await lookAgain(() async {
      expect(spy.asks, greaterThan(0), reason: 'setup: the ids were asked for');
      final rows = await select(
        a.store,
        "SELECT body FROM messages WHERE id = 'old1'",
      );
      expect([for (final r in rows) r['body']], ['earlier']);
    });
  }, timeout: const Timeout(Duration(minutes: 2)));
}
