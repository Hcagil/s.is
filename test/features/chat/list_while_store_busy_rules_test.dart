// The rules of a chat list that waits for a busy store: when it asks again and when it stops.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/drift_stores.dart';
import '../../support/fakes.dart';
import '../../support/store_spy.dart' show eventually;
import 'data/store/store_harness.dart';
import 'list_while_store_busy_support.dart';
import 'list_while_store_busy_test.dart' hide main;

void main() {
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    await saveList(h, key);
  });

  test(
    'loadUnlessBusy: nothing at all while locked, the saved list when free',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final store = driftStore('me', h.dir, key);
      addTearDown(store.close);
      final list = DriftChatListSnapshotStore(store);
      final release = hold(h, key);
      expect(await list.loadUnlessBusy('me'), isNull);
      release();
      final r = await list.loadUnlessBusy('me');
      expect(r, isNotNull);
      expect(r!.saved?.list.map((x) => x.id), ['c1', 'c2']);
    },
  );

  test(
    'loadUnlessBusy: another owner gets an answer without a list',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final store = driftStore('me', h.dir, key);
      addTearDown(store.close);
      final list = DriftChatListSnapshotStore(store);
      final r = await list.loadUnlessBusy('other');
      expect(r, isNotNull);
      expect(r!.saved, isNull);
    },
  );

  test(
    'loadUnlessBusy: a broken store is an answer without a list, not busy',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final store = driftStore('me', h.dir, key);
      await store.close();
      await storeFileIn(h.dir).delete();
      await Directory(storeFileIn(h.dir).path).create();
      final newStore = driftStore('me', h.dir, key);
      addTearDown(newStore.close);
      final list = DriftChatListSnapshotStore(newStore);
      final r = await list.loadUnlessBusy('me');
      expect(r, isNotNull);
      expect(r!.saved, isNull);
    },
  );

  test(
    'ending the app ends the asking',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final release = hold(h, key);
      final s = Sis(h, key, offlineChat());
      await eventually(
        () => s.list.busy >= 2,
        timeout: const Duration(seconds: 20),
        reason: 'asked again',
      );
      s.c.dispose();
      await Future<void>.delayed(const Duration(seconds: 6));
      final n = s.list.asked.where((o) => o == 'me').length;
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(
        s.list.asked.where((o) => o == 'me').length,
        n,
        reason: '${s.list.asked}',
      );
      release();
    },
  );

  test(
    'another account ends the asking for the first',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final release = hold(h, key);
      final s = Sis(h, key, offlineChat());
      await eventually(
        () => s.list.busy >= 2,
        timeout: const Duration(seconds: 20),
        reason: 'asked again',
      );
      s.session.become(const Allowed(alice));
      await Future<void>.delayed(const Duration(seconds: 6));
      final n = s.list.asked.where((o) => o == 'me').length;
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(
        s.list.asked.where((o) => o == 'me').length,
        n,
        reason: '${s.list.asked}',
      );
      release();
    },
  );

  test(
    'with a connection the busy store does not hold the list: the server list, no asking again',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final chat = ChatFake(latency: const Duration(milliseconds: 2))
        ..conversationsResult = Ok([conv('c1', alice, 'server')]);
      final release = hold(h, key);
      final s = Sis(h, key, chat);
      await eventually(
        () => s.preview('c1') == 'server',
        timeout: const Duration(seconds: 10),
        reason: 'server list while locked',
      );
      expect(s.seen.where((x) => x.hasError), isEmpty);
      final n = s.list.asked.length;
      expect(n, 1);
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(s.list.asked.length, n);
      release();
    },
  );

  test(
    'another list read that works while asking wins over the saved list, and live messages still apply',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final release = hold(h, key);
      final s = Sis(h, key, offlineChat());
      await eventually(
        () => s.list.busy >= 2,
        timeout: const Duration(seconds: 20),
        reason: 'asked again',
      );
      s.chat.conversationsResult = Ok([conv('c1', alice, 'server')]);
      await s.c.read(conversationListProvider.notifier).reloadQuietly();
      await eventually(
        () => s.preview('c1') == 'server',
        timeout: const Duration(seconds: 10),
        reason: 'the other read shows',
      );
      await Future<void>.delayed(const Duration(seconds: 6));
      final n = s.list.asked.length;
      release();
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(s.list.asked.length, n, reason: 'still asking');
      expect(s.seen.last.value?.map((x) => x.id), [
        'c1',
      ], reason: 'the saved list came back');
      expect(s.preview('c1'), 'server');
      s.chat.deliver(
        Message(
          id: 'm-live',
          conversationId: 'c1',
          senderId: alice.userId,
          body: 'live',
          createdAt: DateTime.utc(2026, 3, 1, 12),
        ),
      );
      await eventually(
        () => s.preview('c1') == 'live',
        timeout: const Duration(seconds: 10),
        reason: 'live message',
      );
      expect(s.seen.where((x) => x.hasError), isEmpty);
    },
  );
}
