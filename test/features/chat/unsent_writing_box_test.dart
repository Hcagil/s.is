// The writing box and the unsent text: share, early typing, a failed read,
// a missing reply target. Real encrypted store; a restart is a second app.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/share_controller.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_content.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));

class Gate implements DraftStore {
  Gate(this.inner);
  final DraftStore inner;
  int failLoads = 0;            // load throws Exception('disk read failed') this many times, then works
  Completer<void>? readGate;    // if not null, load first awaits readGate!.future, THEN calls inner.load

  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    if (failLoads > 0) {
      failLoads--;
      throw Exception('disk read failed');
    }
    if (readGate != null) {
      await readGate!.future;
    }
    return inner.load(userId, conversationId);
  }

  @override
  Future<void> save(String userId, String conversationId, String text, String? replyToId) {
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
    DraftStore Function(DraftStore)? wrapDrafts,
    ShareIntake? share,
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
    wrapDrafts: wrapDrafts,
    share: share,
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
for (final gone in [false, true]) {
  testWidgets(
    gone
        ? 'the replied-to message is gone: the unsent text is still there, no error'
        : 'control: the replied-to message exists: text and reply bar come back',
    (WidgetTester t) async {
      await start(t, Net());
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      final store = c.read(draftStoreProvider);
      await t.runAsync(() => store.save('u1', 'c1', 'kept words',
          gone ? 'no-such-id' : 'h2'));
      await open(t);
      await wait(t, 3);
      await hop(t);
      expect(
          t.widget<TextField>(byKey('composer-field')).controller!.text,
          'kept words');
      expect(byKey('reply-bar'),
          gone ? findsNothing : findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    },
  );
}
for (final typing in [false, true]) {
  testWidgets(
    typing
        ? 'the first read fails: what he types stays, also after a restart'
        : 'the first read fails, the next open works: the saved text comes back',
    (WidgetTester t) async {
      String box() => t.widget<TextField>(byKey('composer-field')).controller!.text;

      // first app run: save some unsent text
      await start(t, Net());
      await open(t);
      await t.enterText(byKey('composer-field'), 'kept words');
      await wait(t, 2);
      await hop(t);
      await close(t);

      // second run: the first read fails
      Gate? gate;
      await start(t, Net(), wrapDrafts: (s) => gate = Gate(s)..failLoads = 1);
      await open(t);
      await wait(t, 3);
      await hop(t);

      expect(gate!.failLoads, 0, reason: 'the fault was never hit');
      expect(box(), isEmpty);

      if (typing) {
        await t.enterText(byKey('composer-field'), 'typed now');
        await wait(t, 3);
        await hop(t);
        expect('typed now'.allMatches(box()).length, 1,
            reason: 'box: ${box()}');
        await close(t);

        await start(t, Net());
        await open(t);
        await wait(t, 3);
        await hop(t);
        expect('typed now'.allMatches(box()).length, 1,
            reason: 'box: ${box()}');
        expect('kept words'.allMatches(box()).length,
            lessThanOrEqualTo(1),
            reason: 'box: ${box()}');
      } else {
        await t.binding.handlePopRoute();
        await wait(t, 2);
        await hop(t);
        await open(t);
        await wait(t, 3);
        await hop(t);
        expect(box(), 'kept words');
      }

      await close(t);
    },
  );
}
}
