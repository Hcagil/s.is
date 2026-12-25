import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));
Finder text(String s) => find.textContaining(s, findRichText: true);

/// The saved waiting line with faults a phone's disk can have.
class FaultyStore implements SendQueueStore {
  FaultyStore(this.inner);
  final SendQueueStore inner;
  int failSaves = 0;
  bool holdNextSave = false;
  final release = Completer<void>();
  bool holdLoad = false;
  bool failNextLoad = false;
  @override
  Future<List<QueuedRecord>> load(String userId) async {
    if (holdLoad) await Completer<void>().future;
    if (failNextLoad) {
      failNextLoad = false;
      throw Exception('disk read failed');
    }
    return inner.load(userId);
  }

  @override
  Future<void> save(String userId, List<QueuedRecord> records) async {
    if (failSaves > 0) {
      failSaves--;
      throw Exception('disk full');
    }
    if (holdNextSave) {
      holdNextSave = false;
      final old = [...records];
      await release.future;
      return inner.save(userId, old);
    }
    return inner.save(userId, records);
  }

  @override
  Future<void> clear() => inner.clear();
}

/// The unsent text store whose removal never finishes once [holdRemove] is true.
class HeldDrafts implements DraftStore {
  HeldDrafts(this.inner);
  final DraftStore inner;
  bool holdRemove = false;
  int held = 0;
  @override
  Future<StoredDraft?> load(String userId, String conversationId) =>
      inner.load(userId, conversationId);

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) {
    if (holdRemove && text.isEmpty && replyToId == null) {
      held++;
      return Completer<void>().future;
    }
    return inner.save(userId, conversationId, text, replyToId);
  }
}

void main() {
  late Directory dir;
  late String key;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Message old(String id, String body, int min) => Message(
    id: id,
    conversationId: 'c1',
    senderId: 'ub',
    body: body,
    createdAt: DateTime.now().toUtc().subtract(Duration(minutes: min)),
  );

  Future<NetChat> start(
    WidgetTester t,
    Net net, {
    List<Message>? history,
    SendQueueStore Function(SendQueueStore)? wrapQueue,
    DraftStore Function(DraftStore)? wrapDrafts,
  }) => startApp(
    t,
    net: net,
    dir: dir,
    key: key,
    rows: [
      Conversation(
        id: 'c1',
        other: bob,
        lastMessage: 'old two',
        lastMessageAt: DateTime.now().toUtc().subtract(
          const Duration(minutes: 5),
        ),
        lastSenderId: 'ub',
      ),
    ],
    history: history ?? [old('h1', 'old one', 10), old('h2', 'old two', 5)],
    wrapQueue: wrapQueue,
    wrapDrafts: wrapDrafts,
  );

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
    await hop(t);
  }

  Future<void> open(WidgetTester t) async {
    for (
      var i = 0;
      i < 50 && byKey('conversation-c1').evaluate().isEmpty;
      i++
    ) {
      await hop(t);
    }
    await t.tap(byKey('conversation-c1'));
    await hop(t);
  }

  Future<void> wait(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  Net dead() => Net()
    ..up = false
    ..failAfter = const Duration(seconds: 1);

  Future<void> offlineChat(
    WidgetTester t, {
    void Function(FaultyStore)? fault,
    HeldDrafts Function(DraftStore)? drafts,
    bool later = false,
  }) async {
    // A later run starts offline, or the waiting line would be sent at once.
    final net = later ? dead() : Net();
    await start(
      t,
      net,
      wrapQueue: (s) {
        final f = FaultyStore(s);
        fault?.call(f);
        return f;
      },
      wrapDrafts: drafts,
    );
    net.up = false;
    await open(t);
    await wait(t, 3);
  }

  Future<void> send(WidgetTester t, String body) async {
    await t.enterText(byKey('composer-field'), body);
    await wait(t, 2);
    await t.tap(byKey('composer-send'));
    await hop(t);
  }

  Future<void> restartAndCheck(
    WidgetTester t,
    List<String> bodies, {
    bool sent = false,
  }) async {
    final net = dead();
    await start(t, net);
    await open(t);
    await wait(t, 3);
    await hop(t);
    await hop(t);
    final box = t.widget<TextField>(byKey('composer-field')).controller!.text;
    if (sent) expect(box, isEmpty, reason: 'the sent text is in the box again');
    net.restore();
    int times(String body) =>
        net.rows.where((m) => m.body == body).length +
        (box.contains(body) ? 1 : 0);
    final sw = Stopwatch()..start();
    while (bodies.any((b) => !net.rows.any((m) => m.body == b)) &&
        sw.elapsed < const Duration(seconds: 20)) {
      await wait(t, 1);
    }
    await wait(t, 10);
    await hop(t);
    final after = t.widget<TextField>(byKey('composer-field')).controller!.text;
    for (final body in bodies) {
      if (net.rows.any((m) => m.body == body)) {
        expect(
          after,
          isNot(contains(body)),
          reason: '"$body" was sent and still stands in the box',
        );
      }
      expect(
        times(body),
        1,
        reason: '"$body": 0 = lost, 2 = double; box: "$box"',
      );
    }
    final sentBodies = [
      for (final m in net.rows)
        if (bodies.contains(m.body)) m.body,
    ];
    expect(sentBodies, [
      for (final b in bodies)
        if (sentBodies.contains(b)) b,
    ], reason: 'sent out of order');
    if (sent) {
      for (final body in bodies) {
        expect(
          net.rows.where((m) => m.body == body).length,
          1,
          reason: '"$body" must be sent once',
        );
      }
    }
    await close(t);
  }

  testWidgets('control: two runs without a fault keep both messages', (
    t,
  ) async {
    await offlineChat(t);
    await send(t, 'old waiting');
    await close(t);
    await offlineChat(t, later: true);
    await send(t, 'new one');
    await close(t);
    await restartAndCheck(t, ['old waiting', 'new one']);
  });

  testWidgets(
    'the save of the line fails: the text is in the line or in the box',
    (t) async {
      FaultyStore? store;
      await offlineChat(t, fault: (f) => store = f);
      // Every try of the write fails until the app is closed.
      store!.failSaves = 1000;
      await send(t, 'save fails');
      expect(
        store!.failSaves,
        lessThan(1000),
        reason: 'setup: a save was tried',
      );
      await close(t);
      await restartAndCheck(t, ['save fails']);
    },
  );

  testWidgets('an older save that lands late does not remove a newer message', (
    t,
  ) async {
    FaultyStore? store;
    await offlineChat(t, fault: (f) => store = f);
    store!.holdNextSave = true;
    await send(t, 'first text');
    await send(t, 'second text');
    store!.release.complete();
    await hop(t);
    await hop(t);
    await close(t);
    await restartAndCheck(t, ['first text', 'second text']);
  });

  testWidgets(
    'a message sent before the line is loaded does not wipe the waiting ones',
    (t) async {
      await offlineChat(t);
      await send(t, 'old waiting');
      await close(t);
      await offlineChat(t, later: true, fault: (f) => f.holdLoad = true);
      await send(t, 'new one');
      await close(t);
      await restartAndCheck(t, ['old waiting', 'new one']);
    },
  );

  testWidgets('the line fails to load once: nothing saved is wiped', (t) async {
    await offlineChat(t);
    await send(t, 'old waiting');
    await close(t);
    await offlineChat(t, later: true, fault: (f) => f.failNextLoad = true);
    await send(t, 'new one');
    await close(t);
    await restartAndCheck(t, ['old waiting', 'new one']);
  });

  testWidgets(
    'a kill before the unsent text is removed: not in the box again, sent once',
    (t) async {
      HeldDrafts? held;
      FaultyStore? store;
      await offlineChat(
        t,
        drafts: (s) => held = HeldDrafts(s),
        fault: (f) => store = f,
      );
      await t.enterText(byKey('composer-field'), 'only once');
      await wait(t, 2);
      await hop(t);
      StoredDraft? saved;
      held!.inner.load('u1', 'c1').then((d) => saved = d);
      await hop(t);
      expect(saved?.text, 'only once', reason: 'setup: the text is on disk');
      held!.holdRemove = true;
      await t.tap(byKey('composer-send'));
      await hop(t);
      debugPrint('setup held removals=${held!.held}');
      var rows = <QueuedRecord>[];
      store!.inner.load('u1').then((r) => rows = r);
      await hop(t);
      expect(
        rows.map((r) => r.body),
        contains('only once'),
        reason: 'setup: the row is in the line',
      );
      await close(t);
      await restartAndCheck(t, ['only once'], sent: true);
    },
  );
}
