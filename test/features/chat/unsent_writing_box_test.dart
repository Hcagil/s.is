// The writing box and the unsent text: share, early typing, a failed read,
// a missing reply target. Real encrypted store; a restart is a second app.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/share_controller.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_content.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));

class Gate implements DraftStore {
  Gate(this.inner);
  final DraftStore inner;
  int failLoads = 0; // load throws Exception('disk read failed') this many times, then works
  Completer<void>? readGate; // if not null, load first awaits readGate!.future, THEN calls inner.load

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
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) {
    return inner.save(userId, conversationId, text, replyToId);
  }
}

class Intake implements ShareIntake {
  @override
  Future<SharedContent?> take() async => null;
  @override
  Stream<void> get arrivals => const Stream<void>.empty();
  @override
  Future<PickedImage?> readPhoto(SharedItem item) async => null;
  @override
  Future<void> discard(SharedContent content) async {}
}

class Importer implements SharedVideoImporter {
  Importer(this.dir);
  final Directory dir;
  int calls = 0;

  @override
  Future<({VideoSource? source, bool tooLong})> importVideo(
    SharedItem item,
  ) async {
    calls++;
    final own = Directory('${dir.path}/v$calls')..createSync();
    final copy = File(item.path).copySync('${own.path}/video.mp4');
    File('${own.path}/thumb.jpg').writeAsBytesSync([1, 2, 3]);
    return (
      source: VideoSource(
        id: 'v$calls',
        path: copy.path,
        name: item.name,
        size: copy.lengthSync(),
        durationMs: 2000,
        width: 320,
        height: 240,
        thumbPath: '${own.path}/thumb.jpg',
      ),
      tooLong: false,
    );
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
    SharedVideoImporter? importer,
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
    importer: importer,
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

  /// Waits, with a limit, until the store holds [text]: a close right after
  /// typing would come before the save on a slow store.
  Future<void> savedText(WidgetTester t, DraftStore store, String text) async {
    var saved = '';
    for (var i = 0; i < 100 && !saved.contains(text); i++) {
      store.load('u1', 'c1').then((d) => saved = d?.text ?? '');
      await hop(t);
    }
    expect(saved, contains(text), reason: 'setup: "$text" is saved');
  }

  Future<bool> onPhone(WidgetTester t, String id) {
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    final store = c.read(messageStoreProvider) as DriftMessageStore;
    return store.run<bool>(false, (db) async {
      final rows = await db
          .customSelect("SELECT id FROM messages WHERE id = '$id'")
          .get();
      return rows.isNotEmpty;
    });
  }

  for (final gone in [false, true]) {
    testWidgets(
      gone
          ? 'the replied-to message is gone: the unsent text is still there, no error'
          : 'control: the replied-to message exists: text and reply bar come back',
      (WidgetTester t) async {
        await start(t, Net());
        await open(t);
        await until(t, 'the message h2 on the phone', () => onPhone(t, 'h2'));
        await close(t);
        await start(t, Net());
        final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
        final store = c.read(draftStoreProvider);
        var done = false;
        final work = store
            .save('u1', 'c1', 'kept words', gone ? 'no-such-id' : 'h2')
            .whenComplete(() => done = true);
        for (var i = 0; i < 300 && !done; i++) {
          await t.pump(const Duration(milliseconds: 100));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        expect(done, isTrue);
        await work;
        await open(t);
        await wait(t, 3);
        await hop(t);
        expect(
          t.widget<TextField>(byKey('composer-field')).controller!.text,
          'kept words',
        );
        expect(byKey('reply-bar'), gone ? findsNothing : findsOneWidget);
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
        String box() =>
            t.widget<TextField>(byKey('composer-field')).controller!.text;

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
          expect(
            'typed now'.allMatches(box()).length,
            1,
            reason: 'box: ${box()}',
          );
          await savedText(t, gate!.inner, 'typed now');
          await close(t);

          await start(t, Net());
          await open(t);
          await wait(t, 3);
          await hop(t);
          expect(
            'typed now'.allMatches(box()).length,
            1,
            reason: 'box: ${box()}',
          );
          expect(
            'kept words'.allMatches(box()).length,
            lessThanOrEqualTo(1),
            reason: 'box: ${box()}',
          );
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
  testWidgets(
    'typing before the saved row arrives: the saved text, then the typed one on a new line',
    (WidgetTester t) async {
      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;

      // first run: save some unsent text
      await start(t, Net());
      await open(t);
      await t.enterText(byKey('composer-field'), 'kept words');
      await wait(t, 2);
      await hop(t);
      await close(t);

      // second run: the read of the saved row is held
      Gate? gate;
      final held = Completer<void>();
      await start(t, Net(), wrapDrafts: (s) => gate = Gate(s)..readGate = held);
      await open(t);
      await wait(t, 2);
      await hop(t);
      expect(box(), isEmpty, reason: 'setup: the read is still held');

      await t.enterText(byKey('composer-field'), 'typed now');
      await wait(t, 2);
      await hop(t);

      held.complete();
      gate!.readGate = null;
      await wait(t, 3);
      await hop(t);

      void both(String when) {
        expect(box(), 'kept words\ntyped now', reason: when);
      }

      both('when the saved row arrives');
      await savedText(t, gate!.inner, 'typed now');
      await close(t);

      // third run: a restart shows the same
      await start(t, Net());
      await open(t);
      await wait(t, 3);
      await hop(t);
      both('after a restart');
      await close(t);
    },
  );
  for (final video in [false, true]) {
    testWidgets(
      video
          ? 'sharing a video into the chat keeps the typed text and the reply'
          : 'sharing a text into the chat keeps the typed text and the reply',
      (WidgetTester t) async {
        String box() =>
            t.widget<TextField>(byKey('composer-field')).controller!.text;
        final net = Net();
        await start(t, net, share: Intake(), importer: Importer(dir));
        final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
        await open(t);
        await wait(t, 2);
        await hop(t);
        await t.longPress(byKey('message-h2'));
        await wait(t, 2);
        await hop(t);
        await t.tap(byKey('menu-reply'));
        await wait(t, 2);
        await hop(t);
        await t.enterText(byKey('composer-field'), 'my own words');
        await wait(t, 2);
        await hop(t);
        void kept(String when) {
          expect(box(), 'my own words', reason: when);
          expect(byKey('reply-bar'), findsOneWidget, reason: when);
        }

        kept('setup');
        net.up = false;
        final content = video
            ? SharedContent(
                items: [
                  SharedItem(
                    path: '${dir.path}/v.mp4',
                    name: 'v.mp4',
                    isVideo: true,
                  ),
                ],
              )
            : const SharedContent(text: 'shared words', items: []);
        if (video) File('${dir.path}/v.mp4').writeAsBytesSync([1, 2, 3]);
        unawaited(
          c
              .read(pendingShareProvider.notifier)
              .send(content, chatIds: ['c1'], personIds: const [], caption: ''),
        );
        await wait(t, 3);
        await hop(t);
        expect(
          find.text(video ? 'v.mp4' : 'shared words', findRichText: true),
          video ? anything : findsWidgets,
          reason: 'setup: the share arrived in the chat',
        );
        kept('after the share');
        await close(t);
        await start(t, Net()..up = false);
        await open(t);
        await wait(t, 3);
        await hop(t);
        kept('after a restart');
        await close(t);
      },
    );
  }
  testWidgets(
    'text deleted, chat reopened, new text, list reload, kill: only the new text is there',
    (WidgetTester t) async {
      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;
      Future<void> type(String s) async {
        await t.enterText(byKey('composer-field'), s);
        await wait(t, 2);
        await hop(t);
      }

      await start(t, Net());
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      await open(t);
      await type('first words');
      await type('');
      await t.binding.handlePopRoute();
      await wait(t, 2);
      await hop(t);
      await open(t);
      await wait(t, 2);
      await hop(t);
      expect(box(), isEmpty, reason: 'the deleted text is back');
      await type('last words');
      unawaited(c.read(conversationListProvider.notifier).refresh());
      await wait(t, 3);
      await hop(t);
      expect(box(), 'last words', reason: 'after the reload');
      await close(t);
      await start(t, Net());
      await open(t);
      await wait(t, 3);
      await hop(t);
      expect(box(), 'last words', reason: 'after the restart');
      await close(t);
    },
  );
}
