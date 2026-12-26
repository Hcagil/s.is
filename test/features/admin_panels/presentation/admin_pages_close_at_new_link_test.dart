// Whatever wipes the panel files closes the pages above the panels: here the link number changes.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_open_pages.dart';
import '../../../support/talk_picker_host.dart';
import '../application/admin_fakes.dart';

/// The computer was linked again: the same phone, a new link number.
Future<void> newLink(WidgetTester t, TalkPickerHost h) async {
  h.repo.statusResult = const Ok<AdminStatus?>(
    AdminStatus(AdminLinkPhase.linked, epoch: 2),
  );
  h.repo.fetchQueue = [
    [snapRow(20, 1, snapId: 's2', cursor: 5, items: h.items, epoch: 2)],
  ];
  final wiped = h.transfer.wipes;
  unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
  await h.go(t, 60);
  expect(
    h.transfer.wipes,
    greaterThan(wiped),
    reason: 'setup: the files are wiped',
  );
}

void main() {
  // 1. Test that opening any panel page and then a new link closes that page.
  for (final MapEntry<
        String,
        ({
          Finder mark,
          Future<void> Function(WidgetTester, TalkPickerHost) show,
        })
      >
      entry
      in openPages.entries) {
    testWidgets(
      'what wipes the panel files closes the pages: ${entry.key}, a new link',
      (WidgetTester t) async {
        final h = pagesHost();
        await h.open(t);
        await entry.value.show(t, h);
        expect(entry.value.mark, findsWidgets, reason: 'setup: open');
        await newLink(t, h);
        expect(entry.value.mark, findsNothing, reason: 'the page is closed');
        expect(
          find.text('Look here'),
          findsNothing,
          reason: 'typed text is gone',
        );
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }

  // 2. Test that a chat page below the panels stays after a new link.
  testWidgets('a chat page below the panels stays: a new link', (
    WidgetTester t,
  ) async {
    final h = pagesHost();
    await h.home(t);
    await pushChat(t, h);
    await h.tap(t, 'chat-open');
    await h.go(t, 40);
    expect(h.unlocked, isTrue, reason: 'setup');
    await newLink(t, h);
    expect(chatPage, findsOneWidget, reason: 'the chat page is still there');
    expect(t.takeException(), isNull);
    await h.close(t);
  });

  // 3. Test that a chat page opened after the panels stays after a new link.
  testWidgets('a chat page opened after the panels stays: a new link', (
    WidgetTester t,
  ) async {
    final h = pagesHost();
    await h.open(t);
    // Ensure we are on the home page by popping until base-open is found.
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
    await pushChat(t, h);
    expect(find.text('Chat with Maya'), findsOneWidget, reason: 'setup');
    await newLink(t, h);
    expect(
      find.text('Chat with Maya'),
      findsOneWidget,
      reason: 'the open chat stays',
    );
    expect(t.takeException(), isNull);
    await h.close(t);
  });
}
