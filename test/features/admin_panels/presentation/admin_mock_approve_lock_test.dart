import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/mock_leave_frames.dart';
import '../../../support/shown_ids.dart' as ids;
import '../../../support/mock_list_host.dart';
import '../application/admin_fakes.dart';

/// f1 (mock 5) opened from its card in Talk or from the Mock tab; f2 is mock 7.
Future<MockListHost> openedFrom(WidgetTester t, String place) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [
    mockItem('f1', 5, version: 3),
    mockItem('f2', 7, name: 'Other', version: 1),
  ]);
  if (place == 'the chat') {
    await h.openTab(t, 'Talk');
    await h.tap(t, 'admin-conv-tile-c1');
    await h.tap(t, 'admin-mock-open-f1');
  } else {
    await h.openTab(t, 'Mock');
    await h.openMock(t, 'f1');
  }
  expect(viewer, findsOneWidget, reason: 'setup');
  return h;
}

Future<void> step(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
  await t.pump(const Duration(milliseconds: 20));
}

/// Taps Approve and stops in the middle of [moment].
Future<void> approveUntil(WidgetTester t, MockListHost h, String moment) async {
  bool sent() => h.repo.sent.any((m) => '${m['text']}'.startsWith('Approved'));
  await t.tap(k('admin-preview-approve'));
  for (var i = 0; i < 20 && !sent(); i++) {
    await step(t);
  }
  expect(sent(), isTrue, reason: 'setup: sent');
  if (moment == 'the closing') {
    expect(viewer, findsOneWidget, reason: 'setup: still closing');
    return;
  }
  for (var i = 0; i < 60 && viewer.evaluate().isNotEmpty; i++) {
    await step(t);
  }
  for (var i = 0; i < 12; i++) {
    await step(t);
  }
  expect(viewer, findsNothing, reason: 'setup: closed');
}

Future<void> lock(WidgetTester t, MockListHost h) async {
  h.unlock.result = AdminUnlockResult.cancelled;
  await h.away(t, const Duration(minutes: 3), asleep: true);
  await h.back(t);
  await h.go(t, 40);
  expect(h.unlocked, isFalse, reason: 'setup: locked');
}

Future<void> wipe(WidgetTester t, MockListHost h) async {
  h.repo.statusResult = const Ok<AdminStatus?>(null);
  unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
  await h.go(t, 60);
  expect(h.unlocked, isFalse, reason: 'setup: wiped');
}

Future<void> newLink(WidgetTester t, MockListHost h) async {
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

/// Nothing of the mocks is left on any page: viewer findsNothing, and for id in ['f1', 'f2'] both
/// find.byKey(ValueKey('admin-mock-$id'), skipOffstage: false) and
/// find.byKey(ValueKey('admin-mock-row-$id'), skipOffstage: false) findsNothing.
void nothingLeft() {
  expect(viewer, findsNothing, reason: 'viewer should be empty');
  for (final id in ['f1', 'f2']) {
    expect(
      find.byKey(ValueKey('admin-mock-$id'), skipOffstage: false),
      findsNothing,
      reason: 'mock $id should not be on screen',
    );
    expect(
      find.byKey(ValueKey('admin-mock-row-$id'), skipOffstage: false),
      findsNothing,
      reason: 'mock row $id should not be on screen',
    );
  }
}

void main() {
  for (final place in ['the chat', 'the Mock tab']) {
    for (final moment in ['the closing', 'the movement']) {
      for (final pair in [
        ('a lock', lock),
        ('a wipe', wipe),
        ('a new link', newLink),
      ]) {
        final what = pair.$1;
        final event = pair.$2;
        testWidgets(
          'point 8: $what during $moment, opened from $place: nothing is left on screen, no error',
          (t) async {
            final h = await openedFrom(t, place);
            await approveUntil(t, h, moment);
            await event(t, h);
            nothingLeft();
            expect(t.takeException(), isNull);
            await h.close(t);
          },
        );
      }

      testWidgets(
        'point 8: locked during $moment, opened from $place: after the unlock the mock is Approved and whole',
        (t) async {
          final h = await openedFrom(t, place);
          await approveUntil(t, h, moment);
          final asked = h.unlock.calls;
          await h.away(t, const Duration(minutes: 3), asleep: true);
          await h.back(t);
          await h.go(t, 40);
          expect(
            h.unlock.calls,
            greaterThan(asked),
            reason: 'setup: it was locked',
          );
          expect(h.unlocked, isTrue, reason: 'setup: unlocked again');
          expect(viewer, findsNothing);
          expect(
            k('admin-panel-5'),
            place == 'the chat' ? findsNothing : findsOneWidget,
            reason: 'a mock from the chat leads to Talk, not to Mock',
          );
          await h.openTab(t, 'Mock');
          expect(
            find.descendant(
              of: toCheck,
              matching: find.text(ids.toCheck(1)),
              matchRoot: true,
            ),
            findsOneWidget,
          );
          expect(mockRow('f1'), findsNothing);
          expect(lightOfShown(mockRow('f2')), 1);
          await showChip(t, approvedChip);
          await t.tap(approvedChip);
          await h.go(t);
          expect(mockRow('f1'), findsOneWidget);
          expect(lightOfShown(mockRow('f1')), 1);
          expect(t.takeException(), isNull);
          await h.close(t);
        },
      );
    }
  }
}
