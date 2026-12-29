// A message deleted at any point of a page load does not come back from the
// answer asked before the delete, on screen or in the store.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';

import '../../support/store_spy.dart';
import 'stale_page_controller_test.dart' hide main;

/// Stops the app at one chosen point of the page load.
class _Stop extends SpyStore {
  _Stop(super.inner, this.at);
  final String at;
  final reached = Completer<void>();
  final go = Completer<void>();

  Future<void> _point(String p) async {
    if (p != at || reached.isCompleted) return;
    reached.complete();
    await go.future;
  }

  @override
  Future<Set<String>> messageIds(String conversationId) async {
    await _point('before-ids');
    final ids = await super.messageIds(conversationId);
    await _point('ids-to-request');
    return ids;
  }

  @override
  Future<void> reconcilePage(
    String conversationId,
    List<Message> page, {
    required bool reachedStart,
    required Set<String> asked,
    DeleteStamp? askedAt,
  }) async {
    await _point('answer-to-write');
    await super.reconcilePage(
      conversationId,
      page,
      reachedStart: reachedStart,
      asked: asked,
      askedAt: askedAt,
    );
    await _point('write-to-second-read');
  }
}

void main() {
  for (final forEveryone in [true, false]) {
    for (final at in [
      'before-ids',
      'ids-to-request',
      'page-out',
      'answer-to-write',
      'write-to-second-read',
    ]) {
      final how = forEveryone ? 'everyone' : 'me';
      test('delete for $how, $at', () async {
        final a = await start();
        a.chat.history['c1'] = [
          Message(
            id: 'old1',
            conversationId: 'c1',
            senderId: 'u1',
            body: 'earlier',
            createdAt: DateTime.utc(2026),
          ),
        ];
        Future<List<Object?>> stored() async => [
          for (final r in await select(
            a.store,
            "SELECT body FROM messages WHERE id = 'old1'",
          ))
            r['body'],
        ];
        a.c.read(openConversationProvider.notifier).open('c1');
        a.c.listen(messagesProvider, (_, _) {});
        await until('stored', () async => (await stored()).isNotEmpty);
        await quiet();
        a.c.dispose();

        final stop = _Stop(a.store, at);
        a.chat.gate = Completer<void>();
        final b = App(a.store, a.chat, stop);
        await quiet();
        final asks = a.chat.calls.where((x) => x == 'messages:c1').length;
        int asked() =>
            a.chat.calls.where((x) => x == 'messages:c1').length - asks;
        b.c.read(openConversationProvider.notifier).open('c1');
        b.c.listen(messagesProvider, (_, _) {});
        await until('on screen', () => b.shown().any((m) => m.id == 'old1'));

        Future<void> answer() async {
          final g = a.chat.gate!;
          a.chat.gate = Completer<void>(); // later reads never answer
          g.complete();
        }

        if (at == 'before-ids' || at == 'ids-to-request') {
          await until(at, () => stop.reached.isCompleted);
        } else {
          await until('asked', () => asked() > 0);
          await quiet();
          if (at != 'page-out') {
            await answer();
            await until(at, () => stop.reached.isCompleted);
          }
        }
        final message = b.shown().firstWhere((m) => m.id == 'old1');
        final n = b.c.read(messagesProvider.notifier);
        forEveryone
            ? await n.deleteForEveryone(message)
            : await n.hideForMe(message);
        await quiet();
        if (!stop.go.isCompleted) stop.go.complete();
        if (at == 'before-ids' || at == 'ids-to-request') {
          await until('asked', () => asked() > 0);
          await quiet();
          await answer();
        }
        if (at == 'page-out') await answer();
        await quiet();
        await quiet();

        final shown = [
          for (final m in b.shown())
            if (m.id == 'old1') m.body,
        ];
        expect(shown, isNot(contains('earlier')), reason: 'screen');
        expect(await stored(), isNot(contains('earlier')), reason: 'store');
      });
    }
  }
}
