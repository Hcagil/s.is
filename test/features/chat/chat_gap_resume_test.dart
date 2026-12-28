// No hole in an encrypted chat: the change feed brought nothing and more than a page was missed while away; scrolling up reads the phone's store first.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import 'stale_page_controller_test.dart' hide main;

final class _FixedPickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);

  @override
  Future<void> delete() async {}
}

/// An encrypted chat: it has held a locked text.
Future<void> markEncrypted(App a) => DriftSecurityCodeStore(
  store: a.store,
  sessions: OlmKeyEngine(),
  pickleKey: _FixedPickleKey(),
).markHeld('c1', DateTime.utc(2026));

Message msg(int i) => Message(
  id: 'n$i',
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hay $i',
  createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
);

/// Waits for the thing itself, with a limit.
Future<void> arrives(String what, FutureOr<bool> Function() done) async {
  final end = DateTime.now().add(const Duration(seconds: 120));
  while (!await done()) {
    if (DateTime.now().isAfter(end)) fail('never happened: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Every list the screen gets must be an unbroken run of n0..n{last}.
List<String> holes = [];
void watch(App a) {
  a.c.listen(messagesProvider, (_, next) {
    final ids = [for (final m in next.value ?? const <Message>[]) m.id];
    if (ids.isEmpty) return;
    final first = int.parse(ids.first.substring(1));
    for (var k = 0; k < ids.length; k++) {
      if (ids[k] != 'n${first + k}') {
        holes.add('after ${ids[k == 0 ? 0 : k - 1]} comes ${ids[k]}');
        return;
      }
    }
  });
}

Future<int> stored(App a) async => (await select(
  a.store,
  "SELECT id FROM messages WHERE conversation_id = 'c1'",
)).length;

Future<void> scrollToTheStart(App a) async {
  while (a.shown().first.id != 'n0') {
    final before = a.shown().length;
    await a.c.read(messagesProvider.notifier).loadOlder();
    await arrives(
      'older rows above ${a.shown().first.id}',
      () => a.shown().length > before,
    );
  }
}

int around(App a) =>
    a.chat.calls.where((x) => x.startsWith('around:c1')).length;

List<String> ids(int from, int to) => [for (var i = from; i < to; i++) 'n$i'];

List<String> shownIds(App a) => [for (final m in a.shown()) m.id];

Future<App> storedChat(int old) async {
  final a = await start();
  await markEncrypted(a);
  a.chat.answersBefore = true;
  a.chat.history['c1'] = [for (var i = 0; i < old; i++) msg(i)];
  a.c.read(openConversationProvider.notifier).open('c1');
  a.c.listen(messagesProvider, (_, _) {});
  await arrives(
    'open',
    () => a.shown().isNotEmpty && a.shown().last.id == 'n${old - 1}',
  );
  await quiet();
  await scrollToTheStart(a);
  await arrives('all stored', () async => await stored(a) == old);
  return a;
}

Future<App> reopen(App a, List<Message> history) async {
  a.c.dispose();
  final b = App(a.store, a.chat);
  b.chat.history['c1'] = history;
  await quiet();
  watch(b);
  b.c.read(openConversationProvider.notifier).open('c1');
  b.c.listen(messagesProvider, (_, _) {});
  return b;
}

void main() {
  setUp(() => holes = []);

  for (final missed in [50, 51, 60, 130, 500, 501]) {
    final total = 60 + missed;

    test('$missed missed, the app starts again', () async {
      final a = await storedChat(60);
      final b = await reopen(a, [for (var i = 0; i < total; i++) msg(i)]);
      await arrives(
        'newest',
        () => b.shown().isNotEmpty && b.shown().last.id == 'n${total - 1}',
      );
      await quiet();
      expect(holes, isEmpty);
      await scrollToTheStart(b);
      expect(shownIds(b), ids(0, total));
      expect(holes, isEmpty);
      await arrives('all stored', () async => await stored(b) == total);

      final c = await reopen(b, [for (var i = 0; i < total; i++) msg(i)]);
      await arrives(
        'newest',
        () => c.shown().isNotEmpty && c.shown().last.id == 'n${total - 1}',
      );
      await quiet();
      await scrollToTheStart(c);
      expect(shownIds(c), ids(0, total));
      expect(holes, isEmpty);
      expect(await stored(c), total);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('$missed missed, back from the background', () async {
      final a = await storedChat(60);
      watch(a);
      a.chat.history['c1'] = [for (var i = 0; i < total; i++) msg(i)];
      a.c.read(messagesProvider.notifier).catchUp();
      await arrives(
        'newest',
        () => a.shown().isNotEmpty && a.shown().last.id == 'n${total - 1}',
      );
      await quiet();
      expect(holes, isEmpty);
      await scrollToTheStart(a);
      expect(shownIds(a), ids(0, total));
      expect(holes, isEmpty);
      expect(await stored(a), total);
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
