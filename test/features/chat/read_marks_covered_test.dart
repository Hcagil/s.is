// Tests for read marks when a page covers the chat and must leave within 3 seconds.
import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show messageStoreProvider;
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart' show ChangeCursor;
import 'package:sis/features/chat/presentation/profile_pages.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import 'package:sis/features/notifications/application/push_controller.dart'
    show foregroundPushProvider;

import '../../support/offline_app.dart' show hop, listStored, startApp;
import '../../support/offline_net.dart' show Net;
import 'read_above_rig.dart';

class FeedChat extends ReadChat {
  FeedChat(super.net, super.server);

  /// How long the chat's own page takes.
  Duration pageDelay = Duration.zero;

  /// How long the change feed takes.
  Duration feedDelay = Duration.zero;

  /// The next marks that are lost on the way.
  int failMarks = 0;

  /// The next page reads that fail although the network is back.
  int failPages = 0;
  int lostMarks = 0;
  @override
  Future<Result<List<Message>>> messages(String conversationId) async {
    await Future<void>.delayed(pageDelay);
    if (net.up && failPages > 0) {
      failPages--;
      return const Err(NetworkFailure('lost', retryable: true));
    }
    return super.messages(conversationId);
  }

  @override
  Future<Result<void>> markRead(String conversationId) async {
    if (net.up && failMarks > 0) {
      failMarks--;
      lostMarks++;
      return const Err(NetworkFailure('lost', retryable: true));
    }
    return super.markRead(conversationId);
  }

  final missed = <Message>[];
  @override
  Future<Result<ChangeCursor?>> newestChange() async {
    if (await net.gate() case final failure?) return Err(failure);
    return Ok(ChangeCursor(DateTime.utc(2020), 'seed'));
  }

  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    if (await net.gate() case final failure?) return Err(failure);
    await Future<void>.delayed(feedDelay);
    final rows = [
      for (final m in missed)
        if (m.createdAt.isAfter(cursor.updatedAt)) m,
    ];
    return Ok(
      ChangePage(
        rows,
        rows.isEmpty ? null : ChangeCursor(rows.last.createdAt, rows.last.id),
      ),
    );
  }
}

/// A notification that reaches the app in front: the chat's id.
late StreamController<String> pushed;

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  /// Open the chat at the bottom and mark all messages as read.
  Future<void> inChat(WidgetTester t) async {
    await runApp(t);
    await openByTap(t);
    expect(server.unread, 0, reason: 'fixture: all read');
  }

  /// Helper to open the person page over the chat.
  Future<void> openPersonPage(WidgetTester t) async {
    await t.tap(byKey('conversation-title'));
    await hop(t);
    expect(find.byType(PersonScreen), findsOneWidget);
  }

  /// Helper to open the attach sheet over the chat.
  Future<void> openAttachSheet(WidgetTester t) async {
    await t.tap(byKey('composer-attach'));
    await hop(t);
    expect(byKey('attach-photo'), findsOneWidget);
  }

  /// Deliver a live message while the chat is covered.
  Future<Message> deliverLiveMessage(WidgetTester t, String body) async {
    final m = Message(
      id: 'c1-new-${server.rows.length}',
      conversationId: 'c1',
      senderId: 'u2',
      body: body,
      createdAt: DateTime.now().toUtc(),
    );
    chat.deliver(m);
    await hop(t);
    expect(
      server.rows.where((r) => r.id == m.id),
      hasLength(1),
      reason: 'fixture: on the server once',
    );
    return m;
  }

  /// Wait up to 3 seconds without any interaction.
  Future<void> within3s(WidgetTester t) async {
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
  }

  /// Return to the chat screen without closing it.
  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await hop(t);
    expect(find.byType(MessageScreen), findsOneWidget);
  }

  /// Helper that starts the app and re-joins the chat after a missed message.
  Future<StreamController<void>> inChatWithRejoin(WidgetTester t) async {
    final rejoined = StreamController<void>.broadcast();
    pushed = StreamController<String>.broadcast();
    addTearDown(pushed.close);
    addTearDown(rejoined.close);
    await startApp(
      t,
      net: Net(),
      dir: dir,
      key: key,
      rows: const [],
      history: const [],
      chatOf: (net) => chat = FeedChat(net, server),
      rejoined: rejoined.stream,
      extra: [foregroundPushProvider.overrideWithValue(pushed.stream)],
    );
    t.view.physicalSize = const Size(800, 1200);
    await listStored(t);
    chat.confirmAllSubscription();
    await hop(t);
    await openByTap(t);
    expect(server.unread, 0, reason: 'fixture: all read');
    return rejoined;
  }

  /// Helper that puts a message on the server while the phone could not hear it,
  /// then lets the app catch up.
  Future<void> missedThenCaughtUp(
    WidgetTester t,
    StreamController<void> rejoined,
  ) async {
    final m = Message(
      id: 'c1-missed',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'missed',
      createdAt: DateTime.now().toUtc(),
    );
    server.rows.add(m);
    (chat as FeedChat).missed.add(m);
    rejoined.add(null);
    for (var i = 0; i < 5; i++) {
      await hop(t);
    }
    expect(
      loaded(t),
      contains('c1-missed'),
      reason: 'fixture: the catch-up brought it',
    );
  }

  Future<void> awayAndBack(
    WidgetTester t,
    StreamController<void> rejoined, {
    bool httpFirst = true,
    Future<void> Function()? returns,
    bool drawn = true,
  }) async {
    chat.net.up = false;
    final m = Message(
      id: 'c1-missed',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'missed',
      createdAt: DateTime.now().toUtc(),
    );
    server.rows.add(m);
    (chat as FeedChat).missed.add(m);
    await within3s(t);
    expect(
      loaded(t),
      isNot(contains('c1-missed')),
      reason: 'fixture: no network',
    );
    chat.calls.clear();
    if (returns != null) {
      await returns();
    } else if (httpFirst) {
      chat.net.restore();
      await within3s(t);
      rejoined.add(null);
    } else {
      rejoined.add(null);
      await within3s(t);
      chat.net.restore();
    }
    for (var i = 0; i < 45 && !loaded(t).contains('c1-missed'); i++) {
      await t.pump(const Duration(seconds: 1));
      await hop(t);
    }
    // Further up the list stands still: the row comes when he is back down.
    if (!drawn) return;
    expect(
      loaded(t),
      contains('c1-missed'),
      reason: 'fixture: on the phone after the return',
    );
    expect(
      find.textContaining('missed', findRichText: true),
      findsWidgets,
      reason: 'fixture: drawn',
    );
  }

  testWidgets(
    'control: at the bottom and in front, a live message is read at once',
    (t) async {
      await inChat(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await within3s(t);
      expect(server.told, greaterThan(toldBefore));
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  testWidgets(
    'person page over the chat: the sender is not told read while it covers',
    (t) async {
      await inChat(t);
      await openPersonPage(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await within3s(t);
      expect(server.told, toldBefore, reason: 'read while nobody saw it');
      expect(server.unread, 1);
      await endApp(t);
    },
  );

  testWidgets(
    'person page closed: a message that arrived under it is read within 3 s',
    (t) async {
      await inChat(t);
      await openPersonPage(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await back(t);
      await within3s(t);
      expect(server.unread, 0, reason: 'still unread after the page closed');
      expect(server.told, greaterThan(toldBefore));
      await endApp(t);
    },
  );

  testWidgets(
    'attach sheet closed: a message that arrived under it is read within 3 s',
    (t) async {
      await inChat(t);
      await openAttachSheet(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await back(t);
      await within3s(t);
      expect(server.unread, 0, reason: 'still unread after the sheet closed');
      expect(server.told, greaterThan(toldBefore));
      await endApp(t);
    },
  );

  for (final httpFirst in [true, false]) {
    testWidgets(
      'internet gone and back, ${httpFirst ? 'HTTP first' : 'live connection first'}: the message on the screen is read, once',
      (t) async {
        final r = await inChatWithRejoin(t);
        final before = server.told;
        await awayAndBack(t, r, httpFirst: httpFirst);
        await within3s(t);
        await within3s(t);
        expect(
          server.unread,
          0,
          reason: 'still unread; asked since the cut: ${chat.calls}',
        );
        expect(
          server.told,
          before + 1,
          reason: 'asked since the cut: ${chat.calls}',
        );
        await endApp(t);
      },
    );
  }

  for (final (name, page, feed, lost) in [
    ('the change feed answers before the page', 2000, 0, 0),
    ('the page answers before the change feed', 0, 2000, 0),
    ('the first mark is lost on the way', 0, 0, 1),
  ]) {
    for (final httpFirst in [true, false]) {
      testWidgets(
        'internet back (${httpFirst ? 'HTTP first' : 'live connection first'}), $name: the message on the screen is read, once',
        (t) async {
          final r = await inChatWithRejoin(t);
          final before = server.told;
          final phone = chat as FeedChat;
          phone.pageDelay = Duration(milliseconds: page);
          phone.feedDelay = Duration(milliseconds: feed);
          phone.failMarks = lost;
          await awayAndBack(t, r, httpFirst: httpFirst);
          for (var i = 0; i < 5; i++) {
            await within3s(t);
          }
          expect(
            phone.lostMarks,
            lost,
            reason: 'fixture: marks lost on the way',
          );
          expect(
            server.unread,
            0,
            reason: 'still unread; asked since the cut: ${chat.calls}',
          );
          expect(
            server.told,
            before + 1,
            reason: 'asked since the cut: ${chat.calls}',
          );
          await endApp(t);
        },
      );
    }
  }

  for (final road in [
    'a push while the network is gone, then the return',
    'the return, a push, the join later',
    'the return and a push, no join',
    'the return, two joins one second apart',
    'the return, the page read fails once',
    'the live connection brings it before HTTP is back',
    'the live connection brings it before HTTP is back, a join later',
    'a push saved it on the phone before the return',
  ]) {
    testWidgets('$road: the message on the screen is read, once', (t) async {
      final r = await inChatWithRejoin(t);
      final before = server.told;
      await awayAndBack(
        t,
        r,
        returns: () async {
          switch (road) {
            case 'a push while the network is gone, then the return':
              pushed.add('c1');
              await within3s(t);
              chat.net.restore();
              await within3s(t);
              r.add(null);
            case 'a push saved it on the phone before the return':
              unawaited(
                app(t).read(messageStoreProvider).upsertAll([server.rows.last]),
              );
              await hop(t);
              await within3s(t);
              chat.net.restore();
              r.add(null);
            case 'the live connection brings it before HTTP is back':
            case 'the live connection brings it before HTTP is back, a join later':
              // deliver() puts the row on the server too: once only.
              server.rows.removeLast();
              chat.deliver((chat as FeedChat).missed.last);
              await within3s(t);
              chat.net.restore();
              if (road.endsWith('a join later')) {
                await within3s(t);
                r.add(null);
              }
            case 'the return, a push, the join later':
              chat.net.restore();
              pushed.add('c1');
              await within3s(t);
              r.add(null);
            case 'the return and a push, no join':
              chat.net.restore();
              pushed.add('c1');
            case 'the return, two joins one second apart':
              chat.net.restore();
              r.add(null);
              await t.pump(const Duration(seconds: 1));
              r.add(null);
            case 'the return, the page read fails once':
              (chat as FeedChat).failPages = 1;
              chat.net.restore();
              r.add(null);
          }
        },
      );
      for (var i = 0; i < 5; i++) {
        await within3s(t);
      }
      expect(
        (chat as FeedChat).failPages,
        0,
        reason: 'fixture: the page read failed',
      );
      expect(
        server.unread,
        0,
        reason: 'still unread; asked since the cut: ${chat.calls}',
      );
      expect(
        server.told,
        before + 1,
        reason: 'asked since the cut: ${chat.calls}',
      );
      await endApp(t);
    });
  }

  for (final where in [
    'scrolled up',
    'person page over the chat',
    'SIS behind',
  ]) {
    testWidgets(
      'control: internet gone and back, $where: not read, then seen: read once',
      (t) async {
        final r = await inChatWithRejoin(t);
        if (where == 'scrolled up') await readUp(t);
        if (where == 'person page over the chat') await openPersonPage(t);
        if (where == 'SIS behind') {
          await lifecycle(t, const [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]);
        }
        final before = server.told;
        await awayAndBack(t, r, drawn: false);
        await within3s(t);
        await within3s(t);
        expect(server.told, before, reason: 'read while nobody saw it');
        expect(server.unread, 1);
        if (where == 'scrolled up') await goDown(t);
        if (where == 'person page over the chat') await back(t);
        if (where == 'SIS behind') {
          await lifecycle(t, const [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]);
        }
        await within3s(t);
        await within3s(t);
        expect(loaded(t), contains('c1-missed'), reason: 'fixture: seen');
        expect(server.unread, 0, reason: 'seen, but still unread');
        expect(server.told, before + 1);
        await endApp(t);
      },
    );
  }

  testWidgets(
    'control: the live connection brings it before HTTP is back, then SIS is left and opened: read once',
    (t) async {
      final r = await inChatWithRejoin(t);
      final before = server.told;
      await awayAndBack(
        t,
        r,
        returns: () async {
          server.rows.removeLast();
          chat.deliver((chat as FeedChat).missed.last);
          await within3s(t);
          chat.net.restore();
        },
      );
      await within3s(t);
      await lifecycle(t, const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);
      await lifecycle(t, const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await within3s(t);
      expect(server.unread, 0);
      expect(server.told, before + 1);
      await endApp(t);
    },
  );

  testWidgets(
    'control: at the bottom and in front, a message brought by the catch-up is read',
    (t) async {
      final r = await inChatWithRejoin(t);
      await missedThenCaughtUp(t, r);
      await within3s(t);
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  testWidgets(
    'person page closed: a message the catch-up brought under it is read within 3 s',
    (t) async {
      final r = await inChatWithRejoin(t);
      await openPersonPage(t);
      await missedThenCaughtUp(t, r);
      await back(t);
      await within3s(t);
      expect(server.unread, 0, reason: 'still unread after the page closed');
      await endApp(t);
    },
  );
}
