import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../support/waiting_app.dart' show ShrinksAtOnce;

import 'package:sis/features/chat/application/chat_drafts.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import '../../support/attach_flow.dart' show openGrid, openViewer, previewSend;
import '../../support/fakes.dart' show GalleryFake, photoPng;

import 'package:sis/features/chat/domain/gallery.dart';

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

  /// The waiting line of the last [offlineChat].
  FaultyStore? line;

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
        final f = line = FaultyStore(s);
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

  Future<void> send(WidgetTester t, String body) async {
    await t.enterText(byKey('composer-field'), body);
    await wait(t, 2);
    await t.tap(byKey('composer-send'));
    await hop(t);
  }

  /// Waits, with a limit, until the saved line holds [body]: a close right
  /// after the tap would come before the save on a slow store.
  Future<void> lineHolds(WidgetTester t, String body) async {
    var rows = <QueuedRecord>[];
    bool there() => rows.any((r) => r.body == body);
    for (var i = 0; i < 100 && !there(); i++) {
      line!.inner.load('u1').then((r) => rows = r);
      await hop(t);
    }
    expect(there(), isTrue, reason: 'setup: "$body" is in the saved line');
  }

  /// Waits, with a limit, until the box's text [want] is saved: until then the
  /// text stands in the waiting line, and a close shows it there.
  Future<void> boxSaved(WidgetTester t, DraftStore store, String want) async {
    String? saved;
    for (var i = 0; i < 100 && saved != want; i++) {
      store.load('u1', 'c1').then((d) => saved = d?.text);
      await hop(t);
    }
    expect(saved, want, reason: 'setup: the box is saved');
  }

  /// Waits, with a limit, until the box holds [want]; a slow store may need it.
  Future<void> boxHolds(WidgetTester t, String want) async {
    String box() =>
        t.widget<TextField>(byKey('composer-field')).controller!.text;
    for (var i = 0; i < 100 && box() != want; i++) {
      await hop(t);
    }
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

  testWidgets('V1: the unsent text is not wiped when reading it failed', (
    t,
  ) async {
    await offlineChat(t);
    await t.enterText(byKey('composer-field'), 'kept words');
    await wait(t, 2);
    await hop(t);
    await close(t);
    await offlineChat(
      t,
      later: true,
      drafts: (s) => HeldDrafts(s)..failLoad = true,
    );
    // Sending from a box whose saved text was never read.
    await send(t, 'sent now');
    await close(t);
    await offlineChat(t, later: true);
    await hop(t);
    expect(
      t.widget<TextField>(byKey('composer-field')).controller!.text,
      contains('kept words'),
    );
    await close(t);
  });

  Future<List<String>> deleteWhileLoadFails(
    WidgetTester t, {
    required bool delete,
    bool left = false,
  }) async {
    await offlineChat(t);
    await send(t, 'old waiting');
    await lineHolds(t, 'old waiting');
    await close(t);
    FaultyStore? store;
    final net = dead();
    await start(
      t,
      net,
      wrapQueue: (s) => store = FaultyStore(s)..failAllLoads = true,
    );
    for (
      var i = 0;
      i < 50 && byKey('conversation-c1').evaluate().isEmpty;
      i++
    ) {
      await hop(t);
    }
    if (delete) {
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      final list = c.read(conversationListProvider).value!;
      c.read(chatDeleteProvider.notifier).start([
        list.firstWhere((x) => x.id == 'c1'),
      ]);
      await wait(t, 8);
    }
    if (left) {
      // What leaving a group (or being removed) calls, while the line is unread.
      ProviderScope.containerOf(t.element(find.byType(SisApp)))
          .read(sendQueueProvider.notifier)
          .dropForLeft('c1');
      await wait(t, 8);
    }
    store!.failAllLoads = false;
    net.restore();
    await wait(t, 90);
    await hop(t);
    final sent = [for (final m in net.rows) m.body];
    await close(t);
    return sent;
  }

  testWidgets(
    'V2 control: without a delete the waiting message is sent once the line can be read',
    (t) async {
      expect(await deleteWhileLoadFails(t, delete: false), ['old waiting']);
    },
  );

  testWidgets(
    'V2: a message waiting in a deleted chat is still sent once, also when the line is read later',
    (t) async {
      expect(await deleteWhileLoadFails(t, delete: true), ['old waiting']);
    },
  );

  testWidgets(
    'a group he left while the line cannot be read: its old message is not sent and does not come back',
    (t) async {
      expect(await deleteWhileLoadFails(t, delete: false, left: true), isEmpty);
      final net = Net();
      await start(t, net);
      await open(t);
      await wait(t, 90);
      await hop(t);
      expect(net.rows, isEmpty, reason: 'sent at the next start');
      expect(
        t.widget<TextField>(byKey('composer-field')).controller!.text,
        isEmpty,
        reason: 'came back into the box',
      );
      await close(t);
    },
  );

  Future<bool> sourceLeft(WidgetTester t, {required int failedSaves}) async {
    FaultyStore? store;
    await offlineChat(t, fault: (f) => store = f);
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    final source = File('${dir.path}/v1.mov')..writeAsStringSync('x');
    File('${dir.path}/v1.jpg').writeAsStringSync('x');
    // Hold the shrink, so that the save that fails is the one of the shrunk row.
    final videos = c.read(deviceVideosProvider) as ShrinksAtOnce;
    videos.gate = Completer<void>();
    c
        .read(sendQueueProvider.notifier)
        .enqueueVideo(
          'c1',
          VideoSource(
            id: 'v1',
            path: source.path,
            name: 'Beach day.mov',
            size: 3,
            durationMs: 41000,
            width: 1920,
            height: 1080,
            thumbPath: '${dir.path}/v1.jpg',
          ),
        );
    await wait(t, 3);
    await hop(t);
    expect(videos.shrinks, 1, reason: 'setup: the shrink runs');
    store!.failSaves = failedSaves;
    videos.gate!.complete();
    await wait(t, 30);
    await hop(t);
    expect(
      store!.failSaves,
      0,
      reason: 'setup: the saves that had to fail did',
    );
    final left = source.existsSync();
    await close(t);
    return left;
  }

  testWidgets(
    'a waiting line that can never be read: he can still send, or is told',
    (t) async {
      final net = Net();
      await start(
        t,
        net,
        wrapQueue: (s) => FaultyStore(s)..failAllLoads = true,
      );
      await open(t);
      await wait(t, 3);
      Set<String> shown() => {
        for (final w in t.widgetList<Text>(find.byType(Text)))
          w.data ?? w.textSpan?.toPlainText() ?? '',
      };
      final before = shown();
      await send(t, 'broken phone');
      await wait(t, 120);
      await hop(t);
      final sent = net.rows.any((m) => m.body == 'broken phone');
      // The bubble's clock time is not a notice.
      final added = shown().difference(before)
        ..remove('broken phone')
        ..removeWhere((s) => RegExp(r'^\d\d:\d\d$').hasMatch(s));
      final box = t.widget<TextField>(byKey('composer-field')).controller!.text;
      debugPrint('setup sent=$sent box="$box" new on screen=$added');
      await close(t);
      // Whatever is said, the text must survive the next start.
      await offlineChat(t, later: true);
      await hop(t);
      final kept = t
          .widget<TextField>(byKey('composer-field'))
          .controller!
          .text;
      // Until the server has it the text survives; after that it has left the box.
      if (sent) {
        expect(
          kept,
          isNot(contains('broken phone')),
          reason: 'sent, yet back in the box',
        );
      } else {
        expect(
          kept,
          contains('broken phone'),
          reason: 'gone after the restart',
        );
      }
      await close(t);
      expect(
        sent || added.isNotEmpty,
        isTrue,
        reason: 'not sent and nothing said; box: "$box"',
      );
    },
  );

  testWidgets(
    'typed while the line cannot be saved: the sent text and the typed one are both still there',
    (t) async {
      FaultyStore? store;
      await offlineChat(t, fault: (f) => store = f);
      store!.failSaves = 100000;
      await send(t, 'sent unsaved');
      await t.enterText(byKey('composer-field'), 'typed after');
      await wait(t, 2);
      await hop(t);
      await close(t);
      await offlineChat(t, later: true);
      await hop(t);
      final box = t.widget<TextField>(byKey('composer-field')).controller!.text;
      expect(box, contains('sent unsaved'), reason: 'box: "$box"');
      expect(box, contains('typed after'), reason: 'box: "$box"');
      await close(t);
    },
  );

  testWidgets(
    'V3 kill: a source left beside a saved shrunk video is deleted at the next start, others stay',
    (t) async {
      await offlineChat(t);
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      final source = File('${dir.path}/source.mov')..writeAsStringSync('x');
      File('${dir.path}/v1.jpg').writeAsStringSync('x');
      c
          .read(sendQueueProvider.notifier)
          .enqueueVideo(
            'c1',
            VideoSource(
              id: 'v1',
              path: source.path,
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
      expect(
        File('${dir.path}/v1.mp4').existsSync(),
        isTrue,
        reason: 'setup: shrunk',
      );
      await close(t);
      // The app died after the row was saved and before the source was deleted.
      source.writeAsStringSync('x');
      // Another feature's unsent video in its own folder, which no chat row names.
      final other = File('${dir.path}/panel/source.mov')
        ..createSync(recursive: true);
      await offlineChat(t, later: true);
      await wait(t, 10);
      await hop(t);
      expect(source.existsSync(), isFalse, reason: 'left-over source');
      expect(
        other.existsSync(),
        isTrue,
        reason: 'a file no chat row names was deleted',
      );
      expect(
        File('${dir.path}/v1.mp4').existsSync(),
        isTrue,
        reason: 'the waiting video itself',
      );
      await close(t);
    },
  );

  testWidgets(
    'V5: line unreadable, texts still leave in order; the old rows follow once',
    (t) async {
      await offlineChat(t);
      await send(t, 'old waiting');
      await lineHolds(t, 'old waiting');
      await close(t);
      FaultyStore? store;
      final net = Net();
      await start(
        t,
        net,
        wrapQueue: (s) => store = FaultyStore(s)..failAllLoads = true,
      );
      await open(t);
      await wait(t, 3);
      await send(t, 'new a');
      await send(t, 'new b');
      await wait(t, 40);
      await hop(t);
      expect([for (final m in net.rows) m.body], ['new a', 'new b']);
      store!.failAllLoads = false;
      await wait(t, 90);
      await hop(t);
      expect(
        [for (final m in net.rows) m.body],
        ['new a', 'new b', 'old waiting'],
      );
      await close(t);
    },
  );

  testWidgets(
    'V5: line unreadable and the network goes away: sent once when it is back',
    (t) async {
      final net = Net();
      await start(
        t,
        net,
        wrapQueue: (s) => FaultyStore(s)..failAllLoads = true,
      );
      await open(t);
      await wait(t, 15);
      net.up = false;
      net.failAfter = const Duration(seconds: 1);
      await send(t, 'gone away');
      await wait(t, 30);
      expect(net.rows, isEmpty);
      net.restore();
      await wait(t, 60);
      await hop(t);
      expect([for (final m in net.rows) m.body], ['gone away']);
      await close(t);
    },
  );

  testWidgets(
    'V5: a restart while the line is unreadable keeps the unsent text',
    (t) async {
      final online = Net();
      await start(
        t,
        online,
        wrapQueue: (s) => FaultyStore(s)..failAllLoads = true,
      );
      await listShown(t);
      online.up = false;
      online.failAfter = const Duration(seconds: 1);
      await open(t);
      await wait(t, 15);
      await send(t, 'across a restart');
      await wait(t, 3);
      await close(t);
      await restartAndCheck(t, ['across a restart']);
    },
  );

  testWidgets('V6: every save failing, ten minutes hold 15 tries', (t) async {
    FaultyStore? store;
    await offlineChat(t, fault: (f) => store = f);
    store!.failSaves = 100000;
    final before = store!.saveCalls;
    await send(t, 'never saved');
    await wait(t, 600);
    final tries = store!.saveCalls - before;
    debugPrint('setup tries in 600 s: $tries');
    expect(tries, inInclusiveRange(13, 17));
    await close(t);
  });

  testWidgets('two texts sent before the first save lands are both kept', (
    t,
  ) async {
    FaultyStore? store;
    await offlineChat(t, fault: (f) => store = f);
    store!.holdNextSave = true;
    await send(t, 'held one');
    await send(t, 'held two');
    await close(t);
    await restartAndCheck(t, ['held one', 'held two']);
  });

  testWidgets(
    'sent then refused: the text is back in the box, also after a restart',
    (t) async {
      final net = Net()..refuseText = true;
      HeldDrafts? drafts;
      await start(t, net, wrapDrafts: (s) => drafts = HeldDrafts(s));
      await open(t);
      await wait(t, 3);
      await send(t, 'refused words');
      await wait(t, 5);
      await hop(t);
      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;
      expect(net.rows, isEmpty);
      await boxHolds(t, 'refused words');
      expect(box(), 'refused words');
      await boxSaved(t, drafts!.inner, 'refused words');
      await close(t);
      await offlineChat(t, later: true);
      await hop(t);
      await boxHolds(t, 'refused words');
      expect(box(), 'refused words');
      await close(t);
    },
  );

  testWidgets(
    'refused while the line cannot be read: the text is in the box once, also after a restart',
    (t) async {
      final net = Net()..refuseText = true;
      HeldDrafts? drafts;
      await start(
        t,
        net,
        wrapQueue: (s) => FaultyStore(s)..failAllLoads = true,
        wrapDrafts: (s) => drafts = HeldDrafts(s),
      );
      await open(t);
      await wait(t, 3);
      await send(t, 'refused words');
      await wait(t, 40);
      await hop(t);
      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;
      expect(net.rows, isEmpty);
      await boxHolds(t, 'refused words');
      expect(box(), 'refused words');
      await boxSaved(t, drafts!.inner, 'refused words');
      await close(t);
      await offlineChat(t, later: true);
      await hop(t);
      await boxHolds(t, 'refused words');
      expect(box(), 'refused words');
      await close(t);
    },
  );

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

  testWidgets('a waiting video whose file is gone is said once', (t) async {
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
    File('${dir.path}/v1.mp4').deleteSync();
    final notice = find.text(
      lookupAppLocalizations(const Locale('tr')).failMessageSave,
    );
    expect(await showsOnOpen(t, notice), isTrue, reason: 'not said');
    await wait(t, 10);
    await close(t);
    expect(await showsOnOpen(t, notice), isFalse, reason: 'said again');
    await close(t);
  });

  testWidgets('a photo caption while the line cannot be saved is not lost', (
    t,
  ) async {
    final gallery = GalleryFake(
      access: GalleryAccess.full,
      photos: const [GalleryPhoto('p1')],
      allowed: const ['p1'],
    )..thumbnails['p1'] = photoPng;
    final net = Net();
    await startApp(
      t,
      net: net,
      dir: dir,
      key: key,
      rows: [Conversation(id: 'c1', other: bob)],
      history: [old('h1', 'old one', 10)],
      gallery: gallery,
      wrapQueue: (s) => FaultyStore(s)..failSaves = 100000,
    );
    await listShown(t);
    net.up = false;
    net.failAfter = const Duration(seconds: 1);
    await open(t);
    await wait(t, 3);
    await openGrid(t);
    await openViewer(t, 'p1');
    await t.enterText(byKey('preview-caption'), 'caption words');
    await t.pump();
    await previewSend(t);
    await wait(t, 3);
    await hop(t);
    await close(t);
    await restartAndCheck(t, ['caption words']);
  });

  testWidgets('a waiting place survives a restart', (t) async {
    await offlineChat(t);
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    c
        .read(sendQueueProvider.notifier)
        .enqueueLocation(
          'c1',
          const SharedLocation(lat: 41.0, lng: 29.0, name: 'Cafe Ada'),
        );
    await wait(t, 3);
    await hop(t);
    await close(t);
    FaultyStore? store;
    await offlineChat(t, later: true, fault: (f) => store = f);
    await hop(t);
    expect(text('Cafe Ada'), findsWidgets);
    var rows = <QueuedRecord>[];
    store!.inner.load('u1').then((r) => rows = r);
    await hop(t);
    expect(rows, hasLength(1));
    await close(t);
  });

  testWidgets('V3 control: the video source is deleted once its row is saved', (
    t,
  ) async {
    expect(await sourceLeft(t, failedSaves: 0), isFalse);
  });

  testWidgets('V3: the video source is deleted when a later save succeeds', (
    t,
  ) async {
    expect(await sourceLeft(t, failedSaves: 1), isFalse);
  });

  testWidgets('control: two runs without a fault keep both messages', (
    t,
  ) async {
    await offlineChat(t);
    await send(t, 'old waiting');
    await lineHolds(t, 'old waiting');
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
      // The save follows the box's write: wait for the try, not for a time.
      for (var i = 0; i < 100 && store!.failSaves == 1000; i++) {
        await hop(t);
      }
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
    for (var i = 0; i < 100 && store!.holdNextSave; i++) {
      await hop(t);
    }
    expect(store!.holdNextSave, isFalse, reason: 'setup: a save is held');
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
      await lineHolds(t, 'old waiting');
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
    await lineHolds(t, 'old waiting');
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
      await offlineChat(t, drafts: (s) => held = HeldDrafts(s));
      await t.enterText(byKey('composer-field'), 'only once');
      await wait(t, 2);
      await hop(t);
      StoredDraft? saved;
      for (var i = 0; i < 100 && saved?.text != 'only once'; i++) {
        held!.inner.load('u1', 'c1').then((d) => saved = d);
        await hop(t);
      }
      expect(saved?.text, 'only once', reason: 'setup: the text is on disk');
      held!.holdRemove = true;
      await t.tap(byKey('composer-send'));
      await hop(t);
      debugPrint('setup held removals=${held!.held}');
      await lineHolds(t, 'only once');
      await close(t);
      await restartAndCheck(t, ['only once'], sent: true);
    },
  );
}
