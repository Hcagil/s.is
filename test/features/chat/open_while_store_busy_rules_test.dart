// A chat opened while the store is busy: various edge cases.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/core/failure.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'open_while_store_busy_test.dart' hide main;
import 'stale_page_controller_test.dart' hide main;
import 'data/store/store_harness.dart' hide msg;

void main() {
  test('newestUnlessBusy: null while locked, the rows when free', () async {
    final h = await StoreHarness.create();
    final key = await h.newKey();
    final store = h.open(owner: 'u1', key: key);
    addTearDown(store.close);
    await store.upsertAll([msg(0)]);
    final f = lock(h, key);
    expect(await store.newestUnlessBusy('c1', limit: 50), isNull);
    unlock(f);
    expect((await store.newestUnlessBusy('c1', limit: 50))!.map((m) => m.id), [
      'n0',
    ]);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('newestUnlessBusy: a broken store is empty, not busy', () async {
    final h = await StoreHarness.create();
    final key = await h.newKey();
    await Directory(h.file.path).create();
    final store = h.open(owner: 'u1', key: key);
    addTearDown(store.close);
    expect(await store.newestUnlessBusy('c1', limit: 50), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('broken from the start: the error page, one ask, no pause', () async {
    final h = await StoreHarness.create();
    final key = await h.newKey();
    await Directory(h.file.path).create();
    final spy = CountingStore(h, key);
    addTearDown(spy.close);
    final a = App(spy.real, null, spy);
    await quiet();
    a.chat.history.remove('c1');
    a.chat.messagesResult = const Err(offline);
    final seen = watchChat(a);
    await until('error shown', () => seen.any((s) => s.hasError));
    expect(seen.last.error, offline);
    final n = spy.asks;
    expect(n, lessThanOrEqualTo(1));
    await quiet();
    await quiet();
    expect(spy.asks, n);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'breaks while it is being asked again: ends with the error page',
    () async {
      final r = await prepared();
      final f = lock(r.h, r.key);
      final seen = watchChat(r.a);
      await until('asked twice', () => r.spy.busy >= 2);
      f.execute('DROP TABLE messages');
      f.execute('COMMIT');
      f.close();
      await until('error shown', () => seen.any((s) => s.hasError));
      expect(seen.last.error, offline);
      final n = r.spy.asks;
      await quiet();
      await quiet();
      expect(r.spy.asks, n);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final (name, leave) in [
    (
      'closing the chat',
      (App a) => a.c.read(openConversationProvider.notifier).close(),
    ),
    (
      'switching to another chat',
      (App a) => a.c.read(openConversationProvider.notifier).open('g1'),
    ),
  ]) {
    test('$name ends the asking', () async {
      final r = await prepared();
      final f = lock(r.h, r.key);
      watchChat(r.a);
      await until('asked', () => r.spy.busy >= 2);
      leave(r.a);
      await Future.delayed(const Duration(seconds: 8));
      final n = r.spy.asked.where((c) => c == 'c1').length;
      await Future.delayed(const Duration(seconds: 8));
      expect(r.spy.asked.where((c) => c == 'c1').length, n);
      unlock(f);
      await quiet();
      expect(r.a.chat.sent, isEmpty);
      expect(
        r.a.chat.markedRead.where((c) => c == 'c1').length,
        lessThanOrEqualTo(1),
      );
      expect(
        (await select(
          r.spy.real,
          "SELECT id FROM messages WHERE conversation_id = 'c1'",
        )).length,
        1,
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('with a connection a busy store does not hold the chat: shows the server rows and stops asking', () async {
    final r = await prepared();
    r.a.chat.history['c1'] = [msg(0), msg(1)];
    r.a.chat.messagesResult = const Ok([]);
    final f = lock(r.h, r.key);
    final seen = watchChat(r.a);
    await until(
      'server rows shown while locked',
      () => r.a.shown().length == 2,
    );
    expect(seen.where((s) => s.hasError), isEmpty);
    await quiet();
    final n = r.spy.asks;
    await quiet();
    await quiet();
    expect(r.spy.asks, n);
    unlock(f);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
