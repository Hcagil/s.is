import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_viewer_host.dart';

void main() {
  scene('A1a Approve sits directly left of the chat button', (tester) async {
    final h = ViewerHost();
    await openMock(tester, h);
    expect(approve, findsOneWidget);
    expect(chat, findsOneWidget);
    expect(
      find.descendant(
        of: approve,
        matching: find.text(l.adminMockApprove),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    final a = tester.getRect(approve);
    final c = tester.getRect(chat);
    expect(a.right, lessThanOrEqualTo(c.left + 1));
    expect(c.left - a.right, lessThan(24));
    expect((a.center.dy - c.center.dy).abs(), lessThan(8));
    final sem = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Approve this version'), findsOneWidget);
    sem.dispose();
  });

  scene('A1b no conversation: no Approve button', (tester) async {
    final h = ViewerHost();
    await openMock(tester, h, conv: null);
    expect(approve, findsNothing);
    expect(approved, findsNothing);
  });

  scene(
    'A2 tap sends Approved: Mock-M-00012 version 3 to the mock conversation',
    (tester) async {
      final h = ViewerHost();
      await openMock(tester, h, version: 3);
      await tapApprove(tester, h);
      expect(approvals(h), ['Approved: Mock-M-00012 version 3']);
    },
  );

  scene(
    'A3 opened again after its approval: a quiet Approved mark; a tap on it only asks',
    (tester) async {
      final h = ViewerHost();
      await openMock(tester, h);
      await tapApprove(tester, h);
      await closed(tester);
      await openAgain(tester, 'f1');
      expect(approve, findsNothing);
      expect(approved, findsOneWidget);
      expect(
        find.descendant(
          of: approved,
          matching: find.text(l.adminMockApproved),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      final sem = tester.ensureSemantics();
      expect(find.bySemanticsLabel('This version is approved'), findsOneWidget);
      sem.dispose();
      await tester.tap(approved);
      await h.run(
        tester,
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const ValueKey('admin-mock-take-back')),
        findsOneWidget,
        reason: 'the sheet with Take back approval',
      );
      expect(h.repo.sent.where((m) => m['kind'] == 'talk'), hasLength(1));
      expect(approvals(h).length, 1);
      expect(
        find.textContaining('view http'),
        findsOneWidget,
        reason: 'the mark closes nothing',
      );
    },
  );

  scene('A4 a newer version brings the Approve button back', (tester) async {
    final h = ViewerHost();
    await openMock(tester, h, version: 1);
    await tapApprove(tester, h);
    await closed(tester);
    await openAgain(tester, 'f1');
    expect(approved, findsOneWidget);
    await add(tester, h, mockItem('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    expect(approve, findsOneWidget);
    expect(approved, findsNothing);
    await tapApprove(tester, h);
    expect(approvals(h).last, 'Approved: Mock-M-00012 version 2');
  });

  scene('A7 a push without a version sends Approved: Mock-M-00012', (
    tester,
  ) async {
    final h = ViewerHost();
    await openMock(tester, h, version: null);
    await tapApprove(tester, h);
    expect(approvals(h), ['Approved: Mock-M-00012']);
    await closed(tester);
  });
}
