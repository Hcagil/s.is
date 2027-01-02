// test/features/chat/list_fresh_not_replaced_test.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show conversationListProvider;
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/core/failure.dart' show Ok;

import 'list_while_store_busy_screen_test.dart' hide main;
import 'list_while_store_busy_test.dart' show offlineChat, conv, alice, carol;

/// A variant of [BusyList] that pretends nothing was ever saved.
class LateList extends BusyList {
  int asks = 0;
  @override
  Future<({({List<Conversation> list, List<Message> push})? saved})?>
  loadUnlessBusy(String ownerId) async {
    asks++;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (busy) return null;
    return (saved: (list: saved, push: const <Message>[]));
  }
}

class NothingSaved extends LateList {
  @override
  Future<({({List<Conversation> list, List<Message> push})? saved})?>
  loadUnlessBusy(String ownerId) async {
    final r = await super.loadUnlessBusy(ownerId);
    return r == null ? null : (saved: null);
  }
}

void main() {
  for (final pair in [
    ('the older saved list', LateList.new),
    ('the error box', NothingSaved.new),
  ]) {
    final what = pair.$1;
    final ctor = pair.$2;
    testWidgets(
      'the network returns while the store is busy: the fresh list is never replaced by $what',
      (t) async {
        final list = ctor();
        final chat = offlineChat();
        await startApp(t, chat, list);

        // Wait while the store is busy and the app keeps asking.
        for (var i = 0; i < 100; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }

        // Simulate a network response with fresh conversations.
        final asked = list.asks;
        for (var i = 0; i < 100 && list.asks == asked; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(
          list.asks,
          greaterThan(asked),
          reason: 'fixture: an ask is in flight',
        );
        chat.conversationsResult = Ok([
          conv('c1', alice, 'fresh news'),
          conv('c2', carol, 'carol fresh'),
        ]);

        // Trigger a quiet reload (do not await).
        final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
        c.read(conversationListProvider.notifier).reloadQuietly();

        // Let the app process the response.
        for (var i = 0; i < 3; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }

        expect(
          texts(t).any((x) => x.contains('fresh news')),
          isTrue,
          reason: 'fixture: the fresh list is up: ${texts(t)}',
        );

        // Now the store becomes free.
        list.busy = false;

        // Wait for the UI to settle and verify the fresh list is still present.
        for (var i = 0; i < 80; i++) {
          await t.pump(const Duration(milliseconds: 100));
          expect(
            texts(t).any((x) => x.contains('fresh news')),
            isTrue,
            reason: 'the fresh list was replaced: ${texts(t)}',
          );
          expect(
            texts(t).where((x) => x.contains('Try again')).isEmpty,
            isTrue,
          );
        }

        await t.pumpAndSettle();
      },
    );
  }
}
