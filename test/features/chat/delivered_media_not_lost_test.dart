// A delivered photo or video never gets the lost-message line. Helpers copied from never_in_neither_test.dart.
import 'dart:async';
import 'dart:io';

import 'package:sis/features/chat/domain/attachment.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/sis_app.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/l10n/app_localizations.dart';

import 'package:sis/features/chat/application/chat_drafts.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import '../../support/fakes.dart' show photoPng;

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
  bool failAllLoads = false;
  int saveCalls = 0;
  @override
  Future<List<QueuedRecord>> load(String userId) async {
    if (failAllLoads) throw Exception('disk read failed');
    if (holdLoad) await Completer<void>().future;
    if (failNextLoad) {
      failNextLoad = false;
      throw Exception('disk read failed');
    }
    return inner.load(userId);
  }

  @override
  Future<void> save(String userId, List<QueuedRecord> records) async {
    saveCalls++;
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
  bool failLoad = false;
  int held = 0;
  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    if (failLoad) throw Exception('disk read failed');
    return inner.load(userId, conversationId);
  }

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
    await listShown(t);
    net.up = false;
    await open(t);
    await wait(t, 3);
  }

  /// Opens the chat of a new run and tells whether [f] shows within a few seconds.
  Future<bool> showsOnOpen(WidgetTester t, Finder f) async {
    await start(t, dead());
    for (
      var i = 0;
      i < 50 && byKey('conversation-c1').evaluate().isEmpty;
      i++
    ) {
      await hop(t);
    }
    await t.tap(byKey('conversation-c1'));
    var seen = false;
    for (var i = 0; i < 80 && !seen; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      seen = f.evaluate().isNotEmpty;
    }
    return seen;
  }

  testWidgets(
    'delivered photo, killed before the saved row is removed: no lost-message line',
    (t) async {
      await offlineChat(t);
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      c.read(sendQueueProvider.notifier).enqueuePhotos('c1', [
        PickedImage(
          bytes: photoPng,
          contentType: 'image/png',
          extension: 'png',
        ),
      ]);
      await wait(t, 30);
      await hop(t);
      await close(t);
      final net = Net();
      await start(
        t,
        net,
        wrapQueue: (s) => FaultyStore(s)..holdNextSave = true,
      );
      await wait(t, 60);
      await hop(t);
      expect(net.rows, isNotEmpty, reason: 'the photo was not delivered');
      await close(t);
      final notice = find.text(
        lookupAppLocalizations(const Locale('tr')).failMessageSave,
      );
      expect(
        await showsOnOpen(t, notice),
        isFalse,
        reason: 'a delivered photo is reported as not saved',
      );
      await close(t);
    },
  );

  testWidgets(
    'delivered photo while the line cannot be saved: no lost-message line',
    (t) async {
      await offlineChat(t);
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      c.read(sendQueueProvider.notifier).enqueuePhotos('c1', [
        PickedImage(
          bytes: photoPng,
          contentType: 'image/png',
          extension: 'png',
        ),
      ]);
      await wait(t, 30);
      await hop(t);
      await close(t);
      final net = Net();
      await start(t, net, wrapQueue: (s) => FaultyStore(s)..failSaves = 100000);
      await wait(t, 60);
      await hop(t);
      expect(net.rows, isNotEmpty, reason: 'the photo was not delivered');
      await close(t);
      final notice = find.text(
        lookupAppLocalizations(const Locale('tr')).failMessageSave,
      );
      expect(
        await showsOnOpen(t, notice),
        isFalse,
        reason: 'a delivered photo is reported as not saved',
      );
      await close(t);
    },
  );

  testWidgets('control: delivered photo, line saved: no lost-message line', (
    t,
  ) async {
    await offlineChat(t);
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    c.read(sendQueueProvider.notifier).enqueuePhotos('c1', [
      PickedImage(bytes: photoPng, contentType: 'image/png', extension: 'png'),
    ]);
    await wait(t, 30);
    await hop(t);
    await close(t);
    final net = Net();
    await start(t, net);
    await wait(t, 60);
    await hop(t);
    expect(net.rows, isNotEmpty, reason: 'the photo was not delivered');
    await close(t);
    final notice = find.text(
      lookupAppLocalizations(const Locale('tr')).failMessageSave,
    );
    expect(
      await showsOnOpen(t, notice),
      isFalse,
      reason: 'a delivered photo is reported as not saved',
    );
    await close(t);
  });
  testWidgets(
    'delivered video while the line cannot be saved: the next start has no lost-message line',
    (t) async {
      await offlineChat(t);
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      File('${dir.path}/v1.mov').writeAsStringSync('x');
      File('${dir.path}/v1.jpg').writeAsStringSync('x');
      c
          .read(sendQueueProvider.notifier)
          .enqueueVideo(
            'c1',
            VideoSource(
              id: 'v1',
              path: '${dir.path}/v1.mov',
              name: 'Beach day.mov',
              size: 3,
              durationMs: 41000,
              width: 1920,
              height: 1080,
              thumbPath: '${dir.path}/v1.jpg',
            ),
          );
      await wait(t, 30);
      await hop(t);
      await close(t);

      final net = Net();
      await start(t, net, wrapQueue: (s) => FaultyStore(s)..failSaves = 100000);
      await wait(t, 60);
      await hop(t);
      expect(net.rows, isNotEmpty, reason: 'the video was not delivered');
      await close(t);
      final notice = find.text(
        lookupAppLocalizations(const Locale('tr')).failMessageSave,
      );
      expect(
        await showsOnOpen(t, notice),
        isFalse,
        reason: 'a delivered video is reported as not saved',
      );
      await close(t);
    },
  );

  testWidgets('control: delivered video, line saved: no lost-message line', (
    t,
  ) async {
    await offlineChat(t);
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    File('${dir.path}/v1.mov').writeAsStringSync('x');
    File('${dir.path}/v1.jpg').writeAsStringSync('x');
    c
        .read(sendQueueProvider.notifier)
        .enqueueVideo(
          'c1',
          VideoSource(
            id: 'v1',
            path: '${dir.path}/v1.mov',
            name: 'Beach day.mov',
            size: 3,
            durationMs: 41000,
            width: 1920,
            height: 1080,
            thumbPath: '${dir.path}/v1.jpg',
          ),
        );
    await wait(t, 30);
    await hop(t);
    await close(t);

    final net = Net();
    await start(t, net);
    await wait(t, 60);
    await hop(t);
    expect(net.rows, isNotEmpty, reason: 'the video was not delivered');
    await close(t);
    final notice = find.text(
      lookupAppLocalizations(const Locale('tr')).failMessageSave,
    );
    expect(
      await showsOnOpen(t, notice),
      isFalse,
      reason: 'a delivered video is reported as not saved',
    );
    await close(t);
  });
}
