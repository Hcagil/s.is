import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';

import '../../../support/mock_viewer_host.dart';

void main() {
  scene('A5a Approve closes the viewer by itself, once', (tester) async {
    final h = ViewerHost();
    await openMock(tester, h);
    await tapApprove(tester, h);
    await closed(tester);
    expect(approvals(h).length, 1);
    expect(h.handles.single.closes, 1, reason: 'the mock is shut down');
  });

  scene('A5b the approval survives a save and load of the entry', (
    tester,
  ) async {
    final h = ViewerHost();
    await openMock(tester, h);
    await tapApprove(tester, h);
    final e = h.container
        .read(adminFilesProvider)
        .firstWhere((x) => x.id == 'f1');
    expect(e.approved, isTrue);
    final json = e.toJson();
    expect(json['approved'], true);
    expect(AdminFileEntry.fromJson(json)?.approved, isTrue);
  });

  scene('A6a a failed send keeps Approve and says it was not sent', (
    tester,
  ) async {
    final h = ViewerHost();
    await openMock(tester, h);
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await tapApprove(tester, h);
    expect(approve, findsOneWidget);
    expect(approved, findsNothing);
    expect(
      find.descendant(
        of: notice(),
        matching: find.text(l.adminMockApproveNotSent),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('view http'),
      findsOneWidget,
      reason: 'it stays open',
    );
    h.repo.sendResult = null;
    await tapApprove(tester, h);
    await closed(tester);
  });

  scene('A6b a second tap while sending is ignored', (tester) async {
    final h = ViewerHost();
    await openMock(tester, h);
    h.repo.hold = Completer<void>();
    await tester.tap(approve);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final again = approve.evaluate().isNotEmpty ? approve : approved;
    await tester.tap(again, warnIfMissed: false);
    await tester.pump();
    h.repo.hold!.complete();
    await h.run(
      tester,
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(approvals(h).length, 1);
  });
}
