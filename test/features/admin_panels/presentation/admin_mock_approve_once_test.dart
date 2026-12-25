import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_viewer_host.dart';

void main() {
  scene(
    'approve, close, open, approve again on a slow network sends one Approved',
    (tester) async {
      final h = ViewerHost();
      await openMock(tester, h);
      // Hold the send to simulate a slow network
      h.repo.hold = Completer<void>();
      await tapApprove(tester, h);
      // Close the mock
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.textContaining('view http'),
        findsNothing,
        reason: 'setup: the mock is closed',
      );
      // Reopen the mock
      await openAgain(tester, 'f1');
      // If approve button is still present, tap it again
      if (approve.evaluate().isNotEmpty) {
        await tapApprove(tester, h);
      }
      // Complete the held send
      h.repo.hold!.complete();
      h.repo.hold = null;
      await h.run(tester, () async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(seconds: 1));
      expect(approvals(h).length, 1, reason: 'one Approved line');
    },
  );

  scene('a failed approval can be tapped again', (tester) async {
    final h = ViewerHost();
    await openMock(tester, h);
    // Simulate a failed send
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await tapApprove(tester, h);
    // Reset to allow retry
    h.repo.sendResult = null;
    expect(approve, findsOneWidget);
    await tapApprove(tester, h);
    expect(approvals(h).length, 2, reason: 'the second try leaves');
    await closed(tester);
  });
}
