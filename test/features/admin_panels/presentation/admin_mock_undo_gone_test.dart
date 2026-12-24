import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';
import '../application/admin_fakes.dart';

/// Helper that creates a new linked computer and advances time so that
/// the bar would normally disappear after 6 s. The helper is used in
/// several tests to simulate a new link appearing while a bar is active.
Future<void> newLink(WidgetTester t, TakeBackHost h) async {
  h.repo.statusResult = const Ok<AdminStatus?>(
    AdminStatus(AdminLinkPhase.linked, epoch: 2),
  );
  h.repo.sendEpoch = 2;
  h.repo.fetchQueue = [
    [snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: h.items)],
  ];
  unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
  h.now = h.now.add(const Duration(seconds: 3));
  await h.go(t, 20); // advance ~1 s
  expect(h.repo.fetchQueue, isEmpty, reason: 'setup: read');
}

void main() {
  group('admin mock undo bar', () {
    testWidgets('new link while the bar says Taken back: the bar ends', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      await h.takeBack(t, 'f1');
      expect(undoBar, findsOneWidget, reason: 'setup');
      final before = [...h.lines];

      await newLink(t, h);

      expect(undoBar, findsNothing);
      expect(undoButton, findsNothing);
      expect(retryButton, findsNothing);
      expect(h.lines, before);
      await h.close(t);
    });

    testWidgets('new link while the bar says Not sent: the bar ends', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      h.repo.sendResult = const Err(NetworkFailure('x'));
      await h.press(t, undoButton);
      expect(undoBar, findsOneWidget, reason: 'setup');
      final before = [...h.lines];

      await newLink(t, h);

      expect(undoBar, findsNothing);
      expect(undoButton, findsNothing);
      expect(retryButton, findsNothing);
      expect(h.lines, before);
      await h.close(t);
    });

    testWidgets(
      'a send that finishes after a new link leaves no button (approve)',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        final hold = Completer<void>();
        h.repo.slowSend = hold;
        await h.openMock(t, 'f1');
        await t.tap(k('admin-preview-approve'));
        await h.go(t, 4);
        final before = [...h.lines];

        await newLink(t, h);
        hold.complete();
        await h.go(t, 8);

        expect(undoBar, findsNothing);
        expect(undoButton, findsNothing);
        expect(retryButton, findsNothing);
        expect(h.lines, before);
        h.repo.slowSend = null;
        await h.close(t);
      },
    );

    testWidgets(
      'a send that finishes after a new link leaves no button (undo) answer Err',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        await h.approve(t, 'f1');
        expect(undoBar, findsOneWidget, reason: 'setup');
        final hold = Completer<void>();
        h.repo.slowSend = hold;
        await h.press(t, undoButton);
        final before = [...h.lines];

        await newLink(t, h);
        h.repo.sendResult = const Err(NetworkFailure('x'));
        hold.complete();
        await h.go(t, 8);

        expect(undoBar, findsNothing);
        expect(undoButton, findsNothing);
        expect(retryButton, findsNothing);
        expect(h.lines, before);
        h.repo.slowSend = null;
        await h.close(t);
      },
    );

    testWidgets('shipping starts while Approved and Undo: the bar ends', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      expect(undoBar, findsOneWidget, reason: 'setup');
      final before = [...h.lines];

      await h.dashboard(t, approved: listed([(5, 3)]), shipping: {'5': 3});

      expect(undoBar, findsNothing);
      expect(undoButton, findsNothing);
      expect(retryButton, findsNothing);
      expect(h.lines, before);
      await h.close(t);
    });

    testWidgets('shipping starts while Not sent and Try again: the bar ends', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      h.repo.sendResult = const Err(NetworkFailure('x'));
      await h.press(t, undoButton);
      expect(undoBar, findsOneWidget, reason: 'setup');
      expect(retryButton, findsOneWidget, reason: 'setup');
      final before = [...h.lines];

      await h.dashboard(t, approved: listed([(5, 3)]), shipping: {'5': 3});

      expect(undoBar, findsNothing);
      expect(undoButton, findsNothing);
      expect(retryButton, findsNothing);
      expect(h.lines, before);
      await h.close(t);
    });

    testWidgets('a newer version of the mock arrives: the bar ends', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      expect(undoBar, findsOneWidget, reason: 'setup');
      final before = [...h.lines];

      await h.addMocks(t, [mockItem('f3', 5, version: 4)]);

      expect(undoBar, findsNothing);
      expect(undoButton, findsNothing);
      expect(retryButton, findsNothing);
      expect(h.lines, before);
      await h.close(t);
    });

    testWidgets('the mock is deleted: the bar ends', (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      expect(undoBar, findsOneWidget, reason: 'setup');
      final before = [...h.lines];

      await t.runAsync(
        () => h.container.read(adminFilesProvider.notifier).deleteMock('f1'),
      );
      await t.pump();
      await t.pump();

      expect(undoBar, findsNothing);
      expect(undoButton, findsNothing);
      expect(retryButton, findsNothing);
      expect(h.lines, before);
      await h.close(t);
    });
  });
}
