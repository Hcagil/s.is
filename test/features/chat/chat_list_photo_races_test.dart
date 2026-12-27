// Contract: a chat row keeps its shape, and gets its photo in the end, when
// something else happens to it while the photo is still on the way. No frame
// shows a broken row.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/fakes.dart';
import '../profile/avatar_widgets_test.dart'
    show World, byKey, home, picturesIn;
import 'chat_list_refresh_keeps_rows_test.dart' show people, snapshot, watch;

ProviderContainer containerOf(WidgetTester t) => ProviderScope.containerOf(
  t.element(byKey('conversation-c1')),
  listen: false,
);

Future<void> healthy(
  WidgetTester t,
  String when,
  int frames, {
  List<String> rows = const [
    'conversation-c1',
    'conversation-c2',
    'conversation-c3',
  ],
}) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 16));
    expect(t.takeException(), isNull, reason: '$when, frame $i');
    expect(find.byType(ErrorWidget), findsNothing, reason: '$when, frame $i');
    for (final key in rows) {
      expect(byKey(key), findsOneWidget, reason: '$when, frame $i: $key');
    }
    final heights = rows.map((k) => t.getSize(byKey(k)).height).toList();
    final first = heights.first;
    for (var h in heights) {
      expect(
        (h - first).abs() <= 0.5,
        isTrue,
        reason: '$when, frame $i: heights',
      );
    }
  }
}

void photosShown(List<String> rows) {
  for (final key in rows) {
    expect(
      picturesIn(byKey(key)).isNotEmpty,
      isTrue,
      reason: '$key has no photo',
    );
  }
}

const three = ['conversation-c1', 'conversation-c2', 'conversation-c3'];

void main() {
  group('a row keeps its shape while its photo is on the way', () {
    testWidgets(
      'the photo arrives as the person comes online and goes offline',
      (WidgetTester t) async {
        final w = people();
        w.chat.holdAvatars();
        addTearDown(w.chat.releaseAvatars);
        await home(t, w);
        final presence =
            containerOf(t).read(presenceRepositoryProvider) as PresenceFake;
        presence.setOthersOnline({'p1', 'p2'});
        w.chat.releaseAvatars();
        await healthy(t, 'online', 40);
        expect(byKey('online-c1'), findsOneWidget);
        presence.setOthersOnline(<String>{});
        await healthy(t, 'offline', 40);
        expect(byKey('online-c1'), findsNothing);
        await settleImages(t);
        photosShown(three);
      },
    );

    testWidgets(
      'a new message moves the row up while its photo is on the way',
      (WidgetTester t) async {
        final w = people();
        w.chat.holdAvatars();
        addTearDown(w.chat.releaseAvatars);
        await home(t, w);
        w.chat.deliver(
          Message(
            id: 'mx',
            conversationId: 'c3',
            senderId: 'p3',
            body: 'new one',
            createdAt: DateTime.now().toUtc(),
          ),
        );
        await healthy(t, 'moving', 5);
        w.chat.releaseAvatars();
        await healthy(t, 'arrived', 60);
        await settleImages(t);
        expect(
          t.getTopLeft(byKey('conversation-c3')).dy,
          lessThan(t.getTopLeft(byKey('conversation-c1')).dy),
        );
        photosShown(three);
      },
    );

    testWidgets(
      'a row is selected and unselected while its photo is on the way',
      (WidgetTester t) async {
        final w = people();
        w.chat.holdAvatars();
        addTearDown(w.chat.releaseAvatars);
        await home(t, w);
        await t.longPress(byKey('conversation-c1'));
        await healthy(t, 'menu', 30);
        await t.tap(byKey('chat-menu-select'));
        w.chat.releaseAvatars();
        await healthy(t, 'selected', 40);
        expect(byKey('selection-count'), findsOneWidget);
        await t.tap(byKey('conversation-c1'));
        await healthy(t, 'unselected', 40);
        expect(byKey('selection-count'), findsNothing);
        await settleImages(t);
        photosShown(three);
      },
    );

    testWidgets('signing out while photos are on the way breaks nothing', (
      WidgetTester t,
    ) async {
      final w = people();
      w.chat.holdAvatars();
      addTearDown(w.chat.releaseAvatars);
      await home(t, w);
      final auth = containerOf(t).read(authRepositoryProvider) as FakeAuth;
      auth.session = false;
      auth.changes.add(false);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(t.takeException(), isNull);
      }
      w.chat.releaseAvatars();
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(t.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);
      }
      expect(byKey('conversation-c1'), findsNothing, reason: 'still signed in');
    });

    testWidgets('low memory keeps the rows and their photos', (
      WidgetTester t,
    ) async {
      final w = people();
      await home(t, w);
      final before = snapshot(t);
      t.binding.handleMemoryPressure();
      await watch(t, before, 'low memory', 60);
    });

    testWidgets('a damaged and an empty photo do not spoil their rows', (
      WidgetTester t,
    ) async {
      final w = people();
      w.bucket['profile/p1/a.jpg'] = Uint8List.fromList([1, 2, 3]);
      w.bucket['profile/p2/a.jpg'] = Uint8List(0);
      await home(t, w);
      expect(
        w.chat.avatarRequests,
        containsAll(<String>['profile/p1/a.jpg', 'profile/p2/a.jpg']),
      );
      await settleImages(t);
      await healthy(t, 'damaged photo', 20);
      expect(find.text('Person 1'), findsOneWidget);
      expect(find.text('Person 2'), findsOneWidget);
    });

    testWidgets('strange names keep the row shape', (WidgetTester t) async {
      final w = World();
      final names = ['', '   ', '\u{1F600} Smile', 'محمد عبد الله'];
      final conversationsResult = Ok(
        names.asMap().entries.map((e) {
          final i = e.key;
          final name = e.value;
          return Conversation(
            id: 'c$i',
            other: Member(userId: 'p$i', displayName: name),
            lastMessage: 'hi',
            lastMessageAt: DateTime.now().toUtc().subtract(
              Duration(minutes: i + 1),
            ),
            lastSenderId: 'p$i',
          );
        }).toList(),
      );
      w.chat.conversationsResult = conversationsResult;
      await home(t, w);
      // Wide: just after midnight a row shows a date instead of a time, and
      // beside it a name must not wrap.
      t.view.physicalSize = const Size(700, 900) * t.view.devicePixelRatio;
      await healthy(
        t,
        'names',
        5,
        rows: [for (var i = 0; i < names.length; i++) 'conversation-c$i'],
      );
    });
  });
}
