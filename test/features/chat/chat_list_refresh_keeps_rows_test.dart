// Contract: while the chat list refreshes, and after it, the rows on screen
// stay the same rows, a photo already shown stays shown, and the place in the
// list stays. No frame is empty, broken or overlapping.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../profile/avatar_widgets_test.dart'
    show World, byKey, green, home, picturesIn;

// 1. World people()
World people() {
  final w = World();
  final now = DateTime.now().toUtc();
  final list = <Conversation>[];
  for (var i = 0; i < 30; i++) {
    final path = 'profile/p$i/a.jpg';
    w.bucket[path] = green;
    list.add(
      Conversation(
        id: 'c$i',
        other: Member(
          userId: 'p$i',
          displayName: 'Person $i',
          avatarPath: path,
        ),
        lastMessage: 'hi $i',
        lastMessageAt: now.subtract(Duration(minutes: i + 1)),
        lastSenderId: 'p$i',
      ),
    );
  }
  w.chat.conversationsResult = Ok(list);
  return w;
}

// 2. Map<String, Element> snapshot(WidgetTester t)
Map<String, Element> snapshot(WidgetTester t) {
  final map = <String, Element>{};
  for (var i = 0; i < 30; i++) {
    final key = 'conversation-c$i';
    if (byKey(key).evaluate().isNotEmpty) {
      map[key] = t.element(byKey(key));
    }
  }
  expect(map, isNotEmpty);
  return map;
}

// 3. void checkFrame(...)
void checkFrame(
  WidgetTester t,
  Map<String, Element> before,
  String when, {
  bool rects = true,
}) {
  expect(t.takeException(), isNull, reason: when);
  expect(find.byType(ErrorWidget), findsNothing, reason: when);
  for (final key in before.keys) {
    expect(byKey(key), findsOneWidget, reason: '$when: $key is gone');
    expect(
      identical(t.element(byKey(key)), before[key]),
      isTrue,
      reason: '$when: $key was built anew',
    );
    final pictures = picturesIn(byKey(key));
    expect(pictures, isNotEmpty, reason: '$when: $key fell back to initials');
    expect(
      pictures.every((b) => listEquals(b, green)),
      isTrue,
      reason: '$when: $key shows another picture',
    );
  }
  if (rects) {
    {
      final boxes = [for (final key in before.keys) t.getRect(byKey(key))]
        ..sort((a, b) => a.top.compareTo(b.top));
      for (var i = 0; i < boxes.length - 1; i++) {
        final prev = boxes[i];
        final next = boxes[i + 1];
        expect(
          next.height,
          closeTo(prev.height, 0.5),
          reason: '$when: row heights differ',
        );
        expect(
          next.top,
          greaterThanOrEqualTo(prev.bottom - 0.5),
          reason: '$when: rows overlap',
        );
      }
    }
  }
}

// 4. Future<void> watch(...)
Future<void> watch(
  WidgetTester t,
  Map<String, Element> before,
  String when,
  int frames, {
  bool rects = true,
}) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 16));
    checkFrame(t, before, '$when, frame $i', rects: rects);
  }
}

// 5. int reads(World w)
int reads(World w) => w.chat.calls.where((c) => c == 'conversations').length;

// 6. Future<void> refresh(...)
Future<void> refresh(WidgetTester t, String rowKey) async {
  final container = ProviderScope.containerOf(
    t.element(byKey(rowKey)),
    listen: false,
  );
  await container.read(conversationListProvider.notifier).refresh();
}

// main tests
void main() {
  group('the chat list while it refreshes', () {
    testWidgets('control: with no refresh, 60 frames change nothing', (
      WidgetTester t,
    ) async {
      final w = people();
      await home(t, w);
      final before = snapshot(t);
      await watch(t, before, 'idle', 60);
    });

    testWidgets('refresh with a slow answer keeps the rows and their photos', (
      WidgetTester t,
    ) async {
      final w = people();
      await home(t, w);
      final before = snapshot(t);
      final n = reads(w);
      w.chat.holdList();
      addTearDown(w.chat.releaseList);
      final done = refresh(t, 'conversation-c0');
      await watch(t, before, 'waiting', 60);
      expect(reads(w), greaterThan(n));
      w.chat.releaseList();
      await watch(t, before, 'after the answer', 60);
      await done;
    });

    testWidgets('control: a new message in the top chat keeps every row', (
      t,
    ) async {
      final w = people();
      await home(t, w);
      final before = snapshot(t);
      w.chat.deliver(
        Message(
          id: 'mx',
          conversationId: 'c0',
          senderId: 'p0',
          body: 'new one',
          createdAt: DateTime.now().toUtc(),
        ),
      );
      await watch(t, before, 'new message', 60);
      expect(find.textContaining('new one', findRichText: true), findsWidgets);
    });

    testWidgets('pull down keeps the rows and their photos', (t) async {
      final w = people();
      await home(t, w);
      final before = snapshot(t);
      final n = reads(w);
      w.chat.holdList();
      addTearDown(w.chat.releaseList);
      await t.fling(byKey('conversation-c1'), const Offset(0, 400), 1000);
      await watch(t, before, 'pulled', 100, rects: false);
      expect(
        reads(w),
        greaterThan(n),
        reason: 'the pull did not ask the server',
      );
      w.chat.releaseList();
      await watch(t, before, 'after the pull', 60, rects: false);
    });

    testWidgets('refresh keeps the place in the list', (t) async {
      final w = people();
      await home(t, w);
      await t.drag(byKey('conversation-c3'), const Offset(0, -900));
      await t.pumpAndSettle();
      final before = snapshot(t);
      expect(
        before.containsKey('conversation-c0'),
        isFalse,
        reason: 'the list did not scroll',
      );
      final tops = {for (final k in before.keys) k: t.getTopLeft(byKey(k)).dy};
      w.chat.holdList();
      addTearDown(w.chat.releaseList);
      final done = refresh(t, before.keys.first);
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      w.chat.releaseList();
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await done;
      await t.pumpAndSettle();
      for (final k in tops.keys) {
        expect(byKey(k), findsOneWidget, reason: '$k is no longer on screen');
        expect(
          t.getTopLeft(byKey(k)).dy,
          closeTo(tops[k]!, 0.5),
          reason: '$k moved',
        );
      }
    });

    testWidgets(
      'photos stay after a refresh although they cannot be read again',
      (t) async {
        final w = people();
        await home(t, w);
        final before = snapshot(t);
        for (var i = 0; i < 30; i++) {
          w.chat.avatarFailures['profile/p$i/a.jpg'] = const NetworkFailure(
            'No connection',
          );
        }
        w.chat.holdList();
        addTearDown(w.chat.releaseList);
        final done = refresh(t, 'conversation-c0');
        for (var i = 0; i < 60; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        w.chat.releaseList();
        await t.pumpAndSettle();
        await done;
        await t.pumpAndSettle();
        for (final key in before.keys) {
          expect(byKey(key), findsOneWidget);
          expect(
            picturesIn(byKey(key)),
            isNotEmpty,
            reason: '$key fell back to initials',
          );
        }
      },
    );
  });
}
