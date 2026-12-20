// ignore_for_file: library_private_types_in_public_api

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_markdown.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_actions.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_file_row.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import '../../../support/file_fakes.dart';

class _FakeActions implements AdminFileActions {
  String? text;
  bool shareOk = true;
  bool saveOk = true;
  final reads = <String>[];
  final shares = <String>[];
  final saves = <({String path, String name})>[];

  @override
  Future<String?> readText(String path) async {
    reads.add(path);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return text;
  }

  @override
  Future<bool> share(String path) async {
    shares.add(path);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return shareOk;
  }

  @override
  Future<bool> saveToDownloads(String path, String name) async {
    saves.add((path: path, name: name));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return saveOk;
  }
}

const bridge = '11111111-2222-4333-8444-555555555555';

class _Host {
  _Host() {
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
        deviceFilesProvider.overrideWithValue(devices),
        adminFileActionsProvider.overrideWithValue(actions),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
  }

  final repo = FakeAdminRepository();
  final transfer = FakeAdminFileTransfer();
  final devices = DeviceFilesFake();
  final actions = _FakeActions();
  late final ProviderContainer container;
  AdminFilesController get ctrl => container.read(adminFilesProvider.notifier);

  Future<void> seedBridge() async {
    final dash = AdminItem(
      id: 'dashboard',
      kind: 'dashboard',
      seq: 1,
      removed: false,
      fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
    );
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Consumer(
                    builder: (_, ref, _) {
                      final entries = ref.watch(adminFilesProvider);
                      return ListView(
                        children: entries
                            .map((e) => AdminFileRow(entry: e))
                            .toList(),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    addTearDown(container.dispose);
    await tester.pump();
  }

  Future<void> run(WidgetTester tester, Future<void> Function() body) async {
    await tester.runAsync(body);
    await tester.pump();
  }
}

AdminItem item(String id, String name, String mime) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(name: name, mime: mime).toJson(),
    'kind': 'file',
    'v': 1,
  },
);

Future<void> ready(
  WidgetTester t,
  _Host h,
  String name,
  String mime,
  String path,
) async {
  h.transfer.receiveResult = Ok(path);
  await h.run(
    t,
    () => h.ctrl.ingest([item('f1', name, mime)], bridgeUid: bridge),
  );
  await t.pump();
}

Future<void> tapCard(WidgetTester t, _Host h) async {
  await t.tap(find.byKey(const ValueKey('admin-file-f1')));
  await h.run(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pumpAndSettle();
}

Future<void> done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

final body = find.byKey(const ValueKey('admin-text-viewer-body'));
final title = find.byKey(const ValueKey('admin-text-viewer-title'));
final back = find.byKey(const ValueKey('admin-text-viewer-back'));
final l = lookupAppLocalizations(const Locale('en'));

void main() {
  testWidgets('F1 tap a ready .txt opens our text viewer', (tester) async {
    final h = _Host();
    await h.pump(tester);
    h.actions.text = List.generate(60, (i) => 'line $i').join('\n');
    await ready(tester, h, 'a.txt', 'text/plain', '/tmp/in/a.txt');
    await tapCard(tester, h);
    expect(h.actions.reads, ['/tmp/in/a.txt']);
    expect(
      find.descendant(of: title, matching: find.text('a.txt'), matchRoot: true),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: body,
        matching: find.byType(SelectableText),
        matchRoot: true,
      ),
      findsWidgets,
    );
    expect(find.byType(SisMarkdown), findsNothing);
    expect(h.devices.opened, isEmpty);
    final first = find.textContaining('line 0', findRichText: true).first;
    final y0 = tester.getTopLeft(first).dy;
    await tester.drag(body, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dy, lessThan(y0));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(body, findsNothing);
    expect(find.byKey(const ValueKey('admin-file-f1')), findsOneWidget);
    await done(tester);
  });

  testWidgets('F2 tap a ready .md shows it formatted', (tester) async {
    final h = _Host();
    await h.pump(tester);
    h.actions.text =
        '# Big title\n\n- first point\n- second point\n\nsome **strong** word';
    await ready(tester, h, 'x.md', 'text/markdown', '/tmp/in/x.md');
    await tapCard(tester, h);
    expect(find.byType(SisMarkdown), findsOneWidget);
    expect(find.textContaining('Big title', findRichText: true), findsWidgets);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.textContaining('# Big', findRichText: true), findsNothing);
    expect(h.devices.opened, isEmpty);
    await done(tester);
  });

  testWidgets('F3 tap a ready .pdf opens it in a phone app', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await ready(tester, h, 'x.pdf', 'application/pdf', '/tmp/in/x.pdf');
    await tapCard(tester, h);
    expect(h.devices.opened, ['/tmp/in/x.pdf']);
    expect(h.actions.reads, isEmpty);
    expect(body, findsNothing);
    await done(tester);
  });

  testWidgets('F4 no app on the phone can open it', (tester) async {
    final h = _Host();
    await h.pump(tester);
    h.devices.opens = false;
    await ready(tester, h, 'x.pdf', 'application/pdf', '/tmp/in/x.pdf');
    await tapCard(tester, h);
    expect(find.text(l.adminTalkFileNoApp), findsOneWidget);
    expect(find.text(l.adminTalkFileTapToOpen), findsOneWidget);
    expect(body, findsNothing);
    await done(tester);
  });

  testWidgets('F5a unreadable .txt shows an error and no viewer', (
    tester,
  ) async {
    final h = _Host();
    await h.pump(tester);
    h.actions.text = null;
    await ready(tester, h, 'a.txt', 'text/plain', '/tmp/in/a.txt');
    await tapCard(tester, h);
    expect(find.text(l.adminTalkFileOpenFailed), findsOneWidget);
    expect(body, findsNothing);
    expect(h.devices.opened, isEmpty);
    await done(tester);
  });

  testWidgets('F5b unreadable .md shows an error and no viewer', (
    tester,
  ) async {
    final h = _Host();
    await h.pump(tester);
    h.actions.text = null;
    await ready(tester, h, 'x.md', 'text/markdown', '/tmp/in/x.md');
    await tapCard(tester, h);
    expect(find.text(l.adminTalkFileOpenFailed), findsOneWidget);
    expect(body, findsNothing);
    expect(h.devices.opened, isEmpty);
    await done(tester);
  });

  testWidgets('F6 tap a failed card downloads again with progress', (
    tester,
  ) async {
    final h = _Host();
    await h.pump(tester);
    h.transfer.receiveResult = const Err(NetworkFailure('x'));
    await h.run(
      tester,
      () =>
          h.ctrl.ingest([item('f1', 'a.txt', 'text/plain')], bridgeUid: bridge),
    );
    await tester.pump();
    expect(find.text(l.adminTalkFileDownloadFailed), findsOneWidget);
    h.transfer.receiveHold = Completer<Result<String>>();
    await tester.tap(find.byKey(const ValueKey('admin-file-f1')));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text(l.adminTalkFileDownloading), findsOneWidget);
    expect(h.transfer.receives.length, 2);
    h.transfer.receiveHold!.complete(const Ok('/tmp/in/a.txt'));
    await h.run(
      tester,
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.text(l.adminTalkFileTapToOpen), findsOneWidget);
    expect(h.actions.reads, isEmpty);
    expect(body, findsNothing);
    expect(h.devices.opened, isEmpty);
    await done(tester);
  });
}
