// The panels opened again show no old content, not even in the first frame.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/talk_picker_host.dart';

/// Every text that is built, also on a page that its route still hides: the first frame of a new page is built hidden.
Set<String> texts(WidgetTester t) {
  final set = <String>{};
  for (final w in t.widgetList<RichText>(
    find.byType(RichText, skipOffstage: false),
  )) {
    final plain = w.text.toPlainText();
    if (plain.isNotEmpty) set.add(plain);
  }
  return set;
}

Future<void> leave(WidgetTester t, TalkPickerHost h) async {
  for (
    var i = 0;
    i < 6 && find.byKey(const ValueKey('base-open')).evaluate().isEmpty;
    i++
  ) {
    await t.binding.handlePopRoute();
    await h.go(t);
  }
  expect(
    find.byKey(const ValueKey('base-open')),
    findsOneWidget,
    reason: 'setup: home',
  );
}

Future<List<Set<String>>> framesOf(WidgetTester t, int n) async {
  final frames = <Set<String>>[];
  await t.pump(); // first frame
  frames.add(texts(t));
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
    frames.add(texts(t));
  }
  return frames;
}

Future<({TalkPickerHost h, Set<String> open})> openedOnce(
  WidgetTester t,
) async {
  final h = TalkPickerHost();
  await h.home(t);
  await t.tap(find.byKey(const ValueKey('base-open')));
  await h.go(t, 40);
  expect(h.unlocked, isTrue, reason: 'setup: open');
  final open = texts(t);
  expect(h.unlock.calls, 1, reason: 'setup');
  return (h: h, open: open);
}

void main() {
  testWidgets(
    'opened again without a lock: no frame shows old content while the prompt waits',
    (WidgetTester t) async {
      final opened = await openedOnce(t);
      final h = opened.h;
      final open = opened.open;
      await leave(t, h);
      h.unlock.hold = Completer<AdminUnlockResult>();
      await t.tap(find.byKey(const ValueKey('base-open')));
      final frames = await framesOf(t, 40);
      await h.go(t, 20);
      final locked = texts(t);
      final content = open.difference(locked);
      expect(
        content,
        isNotEmpty,
        reason: 'setup: the open page has content of its own',
      );
      for (var i = 0; i < frames.length; i++) {
        expect(frames[i].intersection(content), isEmpty, reason: 'frame $i');
      }
      expect(h.unlock.calls, 2, reason: 'the owner is asked again');
      h.unlock.hold!.complete(AdminUnlockResult.ok);
      h.unlock.hold = null;
      await h.go(t, 40);
      expect(
        texts(t).containsAll(content),
        isTrue,
        reason: 'after the unlock the content is there',
      );
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'opened again without a lock, the prompt is cancelled: no old content',
    (WidgetTester t) async {
      final opened = await openedOnce(t);
      final h = opened.h;
      final open = opened.open;
      await leave(t, h);
      h.unlock.hold = Completer<AdminUnlockResult>();
      await t.tap(find.byKey(const ValueKey('base-open')));
      final frames = await framesOf(t, 40);
      h.unlock.hold!.complete(AdminUnlockResult.cancelled);
      h.unlock.hold = null;
      final after = await framesOf(t, 40);
      await h.go(t, 40);
      final locked = texts(t);
      final content = open.difference(locked);
      expect(
        content,
        isNotEmpty,
        reason: 'setup: the open page has content of its own',
      );
      for (var i = 0; i < frames.length; i++) {
        expect(
          frames[i].intersection(content),
          isEmpty,
          reason: 'frame $i before cancel',
        );
      }
      for (var i = 0; i < after.length; i++) {
        expect(
          after[i].intersection(content),
          isEmpty,
          reason: 'frame $i after cancel',
        );
      }
      await h.close(t);
    },
  );

  testWidgets('opened again after a real lock: no frame shows old content', (
    WidgetTester t,
  ) async {
    final opened = await openedOnce(t);
    final h = opened.h;
    final open = opened.open;
    await leave(t, h);
    await h.away(t, const Duration(minutes: 2, seconds: 5));
    await h.back(t);
    expect(
      h.container.read(adminPanelsProvider.notifier).lock(),
      isTrue,
      reason: 'setup: a real lock',
    );
    await h.go(t);
    h.unlock.hold = Completer<AdminUnlockResult>();
    await t.tap(find.byKey(const ValueKey('base-open')));
    final frames = await framesOf(t, 40);
    await h.go(t, 20);
    final locked = texts(t);
    final content = open.difference(locked);
    expect(
      content,
      isNotEmpty,
      reason: 'setup: the open page has content of its own',
    );
    for (var i = 0; i < frames.length; i++) {
      expect(frames[i].intersection(content), isEmpty, reason: 'frame $i');
    }
    expect(
      h.unlock.calls,
      greaterThan(1),
      reason: 'asked again after real lock',
    );
    h.unlock.hold!.complete(AdminUnlockResult.ok);
    h.unlock.hold = null;
    await h.go(t, 40);
    expect(
      texts(t).containsAll(content),
      isTrue,
      reason: 'after the unlock the content is there',
    );
    await h.close(t);
  });

  testWidgets(
    'the Talk conversation left with one back after the other and opened again: its name is not on the first frames',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await leave(t, h);
      h.unlock.hold = Completer<AdminUnlockResult>();
      await t.tap(find.byKey(const ValueKey('base-open')));
      final frames = await framesOf(t, 40);
      for (var i = 0; i < frames.length; i++) {
        expect(frames[i].contains('Topic'), isFalse, reason: 'frame $i');
      }
      expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsNothing);
      expect(find.byKey(const ValueKey('admin-talk-input')), findsNothing);
      h.unlock.hold!.complete(AdminUnlockResult.ok);
      h.unlock.hold = null;
      await h.go(t, 40);
      await h.close(t);
    },
  );
}
