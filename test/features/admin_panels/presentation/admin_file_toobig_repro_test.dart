import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/file_fakes.dart';
import 'admin_file_harness.dart';

/// Opens the attach card and taps its File tile.
Future<void> chooseFile(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('admin-talk-attach')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.byKey(const ValueKey('attach-file')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

// Too-big notice (B, C) and the attach gate (L9).
void main() {
  final l = lookupAppLocalizations(const Locale('en'));

  testWidgets('B too-big 3', (tester) async {
    final h = FileHost();
    await h.seedBridge();
    await h.pump(tester);
    h.devices.pickResult = const FilePick(tooBig: 3);
    await chooseFile(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.devices.picks, 1);
    expect(find.text(l.adminTalkFileTooBig(3)), findsOneWidget);
    expect(h.transfer.uploads, isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('C too-big 1', (tester) async {
    final h = FileHost();
    await h.seedBridge();
    await h.pump(tester);
    h.devices.pickResult = FilePick(files: [picked('n1')], tooBig: 1);
    await chooseFile(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(l.adminTalkFileTooBig(1)), findsOneWidget);
    expect(find.text(l.adminTalkFileTooBig(3)), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  // L9 repro: red until the attach button is disabled without a bridge uid.
  testWidgets('L9 attach does nothing while the dashboard has no bridge uid', (
    tester,
  ) async {
    final h = FileHost();
    await h.pump(tester);
    await tester.tap(find.byKey(const ValueKey('admin-talk-attach')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('attach-file')), findsNothing);
    expect(h.devices.picks, 0);
  });
}
