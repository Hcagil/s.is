import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/notifications/application/push_controller.dart'
    show pushSourceProvider;
import 'package:sis/features/chat/application/chat_controllers.dart'
    show chatCoveredProvider, conversationListProvider, resumeSettlingProvider;

import '../admin_panels/application/admin_fakes.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import '../../support/offline_app.dart' show hop;
import '../../support/fakes.dart' show PushSourceFake;
import 'read_above_rig.dart';
import 'read_marks_tap_test.dart'
    show two, start, background, state, forA, forB, tapB, chatB, expectBOpen;

void resume(WidgetTester t) {
  state(t, AppLifecycleState.hidden);
  state(t, AppLifecycleState.inactive);
  state(t, AppLifecycleState.resumed);
}

Future<void> hops(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await hop(t);
  }
}

int marksOfA() => two.ids.where((id) => id == 'c1').length;

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  for (final id in ['admin:c-12', 'nope']) {
    testWidgets(
      'at the bottom, tap on a notification of $id 400 ms after the return: A is not marked',
      (t) async {
        await start(
          t,
          false,
          extra: [
            adminPanelsRepositoryProvider.overrideWithValue(
              FakeAdminRepository(),
            ),
            adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
            adminSnapshotStoreProvider.overrideWithValue(
              FakeAdminSnapshotStore(),
            ),
            adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
          ],
        );
        await background(t);
        forA();
        await hop(t);
        resume(t);
        await t.pump(const Duration(milliseconds: 400));
        (app(t).read(pushSourceProvider) as PushSourceFake).openConversation(
          id,
        );
        await hops(t);
        expect(
          find.byType(MessageScreen),
          findsNothing,
          reason: 'fixture: A was closed',
        );
        expect(marksOfA(), 0);
        expect(server.unread, 1);
        await endApp(t);
      },
    );
  }

  for (final id in ['admin:c-12', 'nope']) {
    testWidgets(
      'chat A scrolled up, tap on a notification of $id: A stays unread, no read mark',
      (t) async {
        await start(
          t,
          true,
          extra: [
            adminPanelsRepositoryProvider.overrideWithValue(
              FakeAdminRepository(),
            ),
            adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
            adminSnapshotStoreProvider.overrideWithValue(
              FakeAdminSnapshotStore(),
            ),
            adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
          ],
        );
        await background(t);
        forA();
        await hop(t);
        resume(t);
        (app(t).read(pushSourceProvider) as PushSourceFake).openConversation(
          id,
        );
        await hops(t);
        expect(marksOfA(), 0);
        expect(server.unread, 1);
        expect(
          find.byType(MessageScreen),
          findsNothing,
          reason: 'fixture: A was closed',
        );
        await endApp(t);
      },
    );
  }

  testWidgets(
    'at the bottom, tap on B 400 ms after the return: A is not marked',
    (t) async {
      await start(t, false);
      await background(t);
      forA();
      await hop(t);
      resume(t);
      await t.pump(const Duration(milliseconds: 400));
      tapB(t);
      await hops(t);
      expectBOpen(t, 'b old');
      expect(marksOfA(), 0);
      expect(server.unread, 1);
      await endApp(t);
    },
  );

  testWidgets(
    'at the bottom, tap on B 600 ms after the return: A is marked (known limit)',
    (t) async {
      await start(t, false);
      await background(t);
      forA();
      await hop(t);
      resume(t);
      await t.pump(const Duration(milliseconds: 600));
      tapB(t);
      await hops(t);
      expectBOpen(t, 'b old');
      expect(marksOfA(), 1);
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  testWidgets('a live message during the 500 ms wait: exactly one read mark', (
    t,
  ) async {
    await start(t, false);
    await background(t);
    resume(t);
    await t.pump(const Duration(milliseconds: 100));
    forA();
    await hops(t);
    expect(marksOfA(), 1);
    expect(server.unread, 0);
    await endApp(t);
  });

  testWidgets(
    'app back and hidden again within 500 ms: no mark; the next return marks once',
    (t) async {
      await start(t, false);
      await background(t);
      forA();
      await hop(t);
      resume(t);
      await t.pump(const Duration(milliseconds: 200));
      await background(t);
      await hops(t);
      expect(marksOfA(), 0);
      expect(server.unread, 1);
      resume(t);
      await hops(t);
      expect(marksOfA(), 1);
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  for (final late in [false, true]) {
    testWidgets(
      late
          ? 'control: a message in B after the 500 ms wait is read once'
          : 'a message in B inside the 500 ms wait is read once',
      (t) async {
        await start(t, false);
        await background(t);
        resume(t);
        // The app's clock since the return; the store answers on the real one.
        var ms = 0;
        Future<void> step() async {
          await t.pump(const Duration(milliseconds: 20));
          ms += 20;
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
        }

        await step();
        tapB(t);
        while (ms < 400 &&
            !(loaded(t).contains('c2-0') && chat.hasLiveListener(chatB))) {
          await step();
        }
        // B's first read from the server is over too: only the wait is left.
        while (ms < 400 && !chat.calls.contains('messages:$chatB')) {
          await step();
        }
        for (var i = 0; i < 3; i++) {
          await step();
        }
        expect(chat.calls, contains('messages:$chatB'));
        expectBOpen(t, 'b old');
        expect(
          chat.hasLiveListener(chatB),
          isTrue,
          reason: 'fixture: B hears live messages',
        );
        while (late && ms < 700) {
          await step();
        }
        two.ids.clear();
        final waiting =
            '${app(t).read(resumeSettlingProvider)}, '
            'covered: ${app(t).read(chatCoveredProvider)}';
        forB();
        await step();
        await step();
        expectBOpen(t, 'for b');
        expect(ms, late ? greaterThan(500) : lessThan(500));
        final shownAt = ms;
        // 2.9 s more, so the mark comes within 3 s of the message.
        for (var i = 0; i < 4; i++) {
          await hop(t);
        }
        await t.pump(const Duration(milliseconds: 500));
        expect(
          two.ids,
          [chatB],
          reason:
              'B on screen $shownAt ms after the return, '
              'waiting at delivery: $waiting, marks sent: ${two.ids}',
        );
        final row = app(t)
            .read(conversationListProvider)
            .value!
            .firstWhere((c) => c.id == chatB);
        expect(row.unread, 0, reason: 'no badge on B');
        await endApp(t);
      },
    );
  }
}
