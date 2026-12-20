import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_file_fakes.dart';
import 'admin_file_harness.dart';

import 'package:sis/features/admin_panels/presentation/admin_file_row.dart';

void main() {
  final l = lookupAppLocalizations(const Locale('en'));

  testWidgets('A attach tooltip', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    expect(find.byTooltip(l.adminTalkAttach), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-attach')), findsOneWidget);
  });

  // Down states
  testWidgets('D ready', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.receiveResult = const Ok('/tmp/in/x.bin');
    await h.run(
      tester,
      () => h.ctrl.ingest([fileItem('f1')], bridgeUid: bridge),
    );
    await tester.pump();
    expect(find.text(l.adminTalkFileTapToOpen), findsOneWidget);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('admin-file-f1')),
    );
    expect(semantics.label, contains(l.adminTalkFileTapToOpen));
    sem.dispose();
  });

  testWidgets('E receiving', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.receiveHold = Completer<Result<String>>();
    unawaited(h.ctrl.ingest([fileItem('f1')], bridgeUid: bridge));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text(l.adminTalkFileDownloading), findsOneWidget);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('admin-file-f1')),
    );
    expect(semantics.label, contains(l.adminTalkFileDownloading));
    sem.dispose();
  });

  testWidgets('F failed', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.receiveResult = const Err(NetworkFailure('x'));
    await h.run(
      tester,
      () => h.ctrl.ingest([fileItem('f1')], bridgeUid: bridge),
    );
    await tester.pump();
    expect(find.text(l.adminTalkFileDownloadFailed), findsOneWidget);
    expect(find.text(l.adminTalkFileNotSent), findsNothing);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('admin-file-f1')),
    );
    expect(semantics.label, contains(l.adminTalkFileDownloadFailed));
    sem.dispose();
  });

  testWidgets('G expired', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    await h.run(
      tester,
      () => h.ctrl.ingest([
        fileItem('f1', exp: testNowSeconds - 10),
      ], bridgeUid: bridge),
    );
    await tester.pump();
    expect(find.text(l.adminTalkFileExpired), findsOneWidget);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('admin-file-f1')),
    );
    expect(semantics.label, contains(l.adminTalkFileExpired));
    sem.dispose();
  });

  testWidgets('H updateNeeded', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    await h.run(tester, () => h.ctrl.ingest([fileItem('f1')]));
    await tester.pump();
    expect(find.text(l.adminTalkFileUpdateNeeded), findsOneWidget);
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('admin-file-f1')),
    );
    expect(semantics.label, contains(l.adminTalkFileUpdateNeeded));
    sem.dispose();
  });

  // Up states
  testWidgets('K sending', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.uploadHold = Completer<Result<AdminFilePointer>>();
    unawaited(
      h.ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text(l.adminAnswerSending), findsOneWidget);
    final semantics = tester.getSemantics(find.byType(AdminFileRow));
    expect(semantics.label, contains(l.adminAnswerSending));
    sem.dispose();
  });

  testWidgets('L sent', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.uploadResult = Ok(testPointer(dir: AdminFileDir.up));
    await h.run(
      tester,
      () => h.ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      ),
    );
    await tester.pump();
    expect(find.text(l.deliverySent), findsOneWidget);
    expect(h.repo.sent.length, 1);
    final semantics = tester.getSemantics(find.byType(AdminFileRow));
    expect(semantics.label, contains(l.deliverySent));
    sem.dispose();
  });

  testWidgets('M failed', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.uploadResult = const Err(NetworkFailure('x'));
    await h.run(
      tester,
      () => h.ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      ),
    );
    await tester.pump();
    expect(find.text(l.adminTalkFileNotSent), findsOneWidget);
    expect(find.text(l.adminTalkFileDownloadFailed), findsNothing);
    final semantics = tester.getSemantics(find.byType(AdminFileRow));
    expect(semantics.label, contains(l.adminTalkFileNotSent));
    sem.dispose();
  });

  // Interaction tests
  testWidgets('N open ready: a non-text file opens in a phone app', (
    tester,
  ) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.receiveResult = const Ok('/tmp/in/x.bin');
    final bin = AdminItem(
      id: 'f1',
      kind: 'file',
      seq: 1,
      removed: false,
      fields: {
        ...testPointer(
          name: 'x.bin',
          mime: 'application/octet-stream',
        ).toJson(),
        'kind': 'file',
        'v': 1,
      },
    );
    await h.run(tester, () => h.ctrl.ingest([bin], bridgeUid: bridge));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('admin-file-f1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.devices.opened, ['/tmp/in/x.bin']);
    sem.dispose();
  });

  testWidgets('O tap on failed down row retries', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.receiveResult = const Err(NetworkFailure('x'));
    await h.run(
      tester,
      () => h.ctrl.ingest([fileItem('f1')], bridgeUid: bridge),
    );
    await tester.pump();
    h.transfer.receiveResult = const Ok('/tmp/in/y.bin');
    await tester.tap(find.byKey(const ValueKey('admin-file-f1')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(h.transfer.receives.length, 2);
    expect(find.text(l.adminTalkFileTapToOpen), findsOneWidget);
    sem.dispose();
  });

  testWidgets('P tap on failed up row retries', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    h.transfer.uploadResult = const Err(NetworkFailure('x'));
    await h.run(
      tester,
      () => h.ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      ),
    );
    await tester.pump();
    h.transfer.uploadResult = Ok(testPointer(dir: AdminFileDir.up));
    await tester.tap(find.byType(AdminFileRow));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(h.transfer.uploads.length, 2);
    sem.dispose();
  });

  testWidgets('Q tapping expired row', (tester) async {
    final h = FileHost();
    await h.pump(tester);
    final sem = tester.ensureSemantics();
    await h.run(
      tester,
      () => h.ctrl.ingest([
        fileItem('f1', exp: testNowSeconds - 10),
      ], bridgeUid: bridge),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('admin-file-f1')));
    await tester.pump();
    expect(h.devices.opened, isEmpty);
    sem.dispose();
  });
}
