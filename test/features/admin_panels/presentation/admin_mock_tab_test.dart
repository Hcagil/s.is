// ignore_for_file: library_private_types_in_public_api

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/presentation/admin_file_row.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import '../../../support/file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';

AdminItem convItem(String id) => AdminItem(
  id: 'c:$id',
  kind: 'talk',
  seq: 1,
  removed: false,
  fields: {
    'id': id,
    'topic': 'Topic $id',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    'hist_at': 1,
  },
);

const hex1 = '11111111111111111111111111111111';
const hex2 = '22222222222222222222222222222222';
const hex3 = '33333333333333333333333333333333';

AdminItem mockItem(String id, int n, String name, String hex) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(
      path: '$bridge/$hex',
      name: 'mock.zip',
      mime: 'application/zip',
      conv: 'c1',
      exp: testNowSeconds + 3 * 86400,
    ).toJson(),
    'view': 'preview',
    'mock': n,
    'mockName': name,
    'kind': 'file',
    'v': 1,
  },
);

Future<void> addMock(
  WidgetTester t,
  _Host h,
  AdminItem item,
  String localPath,
) async {
  h.transfer.receiveResult = Ok(localPath);
  await h.run(t, () async {
    await h.ctrl.ingest([item], bridgeUid: bridge);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await t.pumpAndSettle();
}

Future<void> mount(WidgetTester t, _Host h) async {
  await h.run(t, h.seedBridge);
  addTearDown(h.container.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AdminPanelsScreen(),
      ),
    ),
  );
  await t.pumpAndSettle();
}

/// Opens Admin Panels the way production does (showAdminPanels), under [locale].
Future<void> mountRoute(WidgetTester t, _Host h, Locale locale) async {
  await h.run(t, h.seedBridge);
  addTearDown(h.container.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              key: const ValueKey('base-open'),
              onPressed: () => showAdminPanels(ctx),
              child: const Text('Base'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('base-open')));
  await t.pumpAndSettle();
}

Set<String> shownTexts() => find
    .byType(Text)
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .toSet();

Future<void> tapTab(WidgetTester t, String label) async {
  final item = find.descendant(
    of: find.byKey(const ValueKey('admin-bottom-bar')),
    matching: find.text(label),
  );
  // the bar shows 5 buttons; the 6th is reached by scrolling the row
  await t.dragUntilVisible(
    item,
    find.byKey(const ValueKey('admin-bottom-bar')),
    const Offset(-150, 0),
  );
  await t.tap(item);
  await t.pumpAndSettle();
}

Finder row(String id) => find.byKey(ValueKey('admin-mock-$id'));

final l = lookupAppLocalizations(const Locale('en'));

class _FakeHandle implements PreviewHandle {
  _FakeHandle(this.entryUri);
  @override
  final Uri entryUri;
  final failedC = Completer<void>();
  int closes = 0;
  @override
  Future<void> get failed => failedC.future;
  @override
  Future<void> close() async => closes++;
}

class _Host {
  _Host() {
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(nowS * 1000, isUtc: true),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
        deviceFilesProvider.overrideWithValue(devices),
        previewOpenerProvider.overrideWithValue((p) async {
          opened.add(p);
          return openWith != null ? openWith!(p) : handle;
        }),
        previewViewProvider.overrideWithValue((uri) => Text('view $uri')),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
  }

  final repo = FakeAdminRepository();
  final transfer = FakeAdminFileTransfer();
  final devices = DeviceFilesFake();
  late final ProviderContainer container;
  AdminFilesController get ctrl => container.read(adminFilesProvider.notifier);
  final opened = <String>[];
  late _FakeHandle handle = _FakeHandle(
    Uri.parse('http://127.0.0.1:4321/t0k/index.html'),
  );
  Future<PreviewHandle> Function(String p)? openWith;
  int nowS = testNowSeconds;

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
        snapRow(1, 1, cursor: 5, items: [dash, convItem('c1')]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
  }

  Future<void> run(WidgetTester tester, Future<void> Function() body) async {
    await tester.runAsync(body);
    await tester.pump();
  }
}

void main() {
  testWidgets('Mock is the sixth and last tab', (tester) async {
    final h = _Host();
    await mount(tester, h);
    final item = find.descendant(
      of: find.byKey(const ValueKey('admin-bar-5')),
      matching: find.text(l.adminMockTab),
    );
    await tester.dragUntilVisible(
      item,
      find.byKey(const ValueKey('admin-bottom-bar')),
      const Offset(-150, 0),
    );
    expect(item, findsOneWidget);
  });

  testWidgets('an empty Mock tab says Nothing to check', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await tapTab(tester, l.adminMockTab);
    await tester.tap(find.byKey(const ValueKey('admin-mock-filter-open')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing to check'), findsOneWidget);
  });

  testWidgets('rows show number, name and date, newest first', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(tester, h, mockItem('f1', 5, 'Alpha', hex1), '/tmp/in/a.zip');
    h.nowS += 86400;
    await addMock(tester, h, mockItem('f2', 7, 'Beta', hex2), '/tmp/in/b.zip');
    await tapTab(tester, l.adminMockTab);
    expect(
      tester.getTopLeft(row('f2')).dy < tester.getTopLeft(row('f1')).dy,
      isTrue,
    );
    expect(
      find.descendant(
        of: row('f2'),
        matching: find.textContaining('Mock\u2011M\u201100007'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row('f2'), matching: find.textContaining('Beta')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('f2'),
        matching: find.textContaining('18\u00a0Dec'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('f1'),
        matching: find.textContaining('17\u00a0Dec'),
      ),
      findsOneWidget,
    );
    expect(find.text(l.adminMockEmpty), findsNothing);
  });

  testWidgets('a replaced mock is one row, on top', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(tester, h, mockItem('f1', 5, 'Alpha', hex1), '/tmp/in/a.zip');
    h.nowS += 86400;
    await addMock(tester, h, mockItem('f2', 7, 'Beta', hex2), '/tmp/in/b.zip');
    h.nowS += 86400;
    await addMock(
      tester,
      h,
      mockItem('f3', 5, 'Alpha v2', hex3),
      '/tmp/in/c.zip',
    );
    await tapTab(tester, l.adminMockTab);
    expect(find.byKey(ValueKey('admin-mock-f1')), findsNothing);
    expect(
      tester.getTopLeft(row('f3')).dy < tester.getTopLeft(row('f2')).dy,
      isTrue,
    );
    expect(find.textContaining('Mock\u2011M\u201100005'), findsOneWidget);
  });

  testWidgets('tapping a row opens it full screen', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(tester, h, mockItem('f1', 5, 'Alpha', hex1), '/tmp/in/a.zip');
    await tapTab(tester, l.adminMockTab);
    await tester.tap(row('f1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(h.opened, ['/tmp/in/a.zip']);
    expect(
      find.text('view http://127.0.0.1:4321/t0k/index.html'),
      findsOneWidget,
    );
    expect(find.text(l.adminPreviewClose), findsOneWidget);
  });

  testWidgets('long-press Delete removes the row and its zip', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, l.adminMockTab);
    await tester.longPress(row('f1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-mock-delete')));
    await tester.pumpAndSettle();
    expect(row('f1'), findsNothing);
    expect(h.transfer.deletedFiles, contains('/tmp/in/a.zip'));
    expect(find.text('Nothing to check'), findsOneWidget);
  });

  testWidgets('long-press then closing the sheet keeps the mock', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, l.adminMockTab);
    await tester.longPress(row('f1'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(row('f1'), findsOneWidget);
    expect(h.transfer.deletedFiles, isEmpty);
  });

  testWidgets('Talk shows a pressable Mock line, never a file bubble', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, 'Talk');
    await tester.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await tester.pumpAndSettle();
    final mockRow = find.byKey(const ValueKey('admin-mock-row-f1'));
    expect(mockRow, findsOneWidget);
    expect(
      find.descendant(
        of: mockRow,
        matching: find.textContaining('Mock\u2011M\u201100012'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: mockRow,
        matching: find.textContaining('Login screen'),
      ),
      findsOneWidget,
    );
    expect(find.byType(AdminFileRow), findsNothing);
    expect(find.text('mock.zip'), findsNothing);
  });

  testWidgets(
    'pressing the Mock line opens that mock; Close is back in the chat',
    (tester) async {
      final h = _Host();
      await mount(tester, h);
      await addMock(
        tester,
        h,
        mockItem('f1', 12, 'Login screen', hex1),
        '/tmp/in/a.zip',
      );
      await tapTab(tester, 'Talk');
      await tester.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
      await tester.pumpAndSettle();
      final mockRow = find.byKey(const ValueKey('admin-mock-row-f1'));
      await tester.tap(mockRow);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(h.opened, ['/tmp/in/a.zip']);
      await tester.tap(find.text(l.adminPreviewClose));
      await tester.pumpAndSettle();
      expect(find.text(l.adminPreviewClose), findsNothing);
      expect(mockRow, findsOneWidget);
      expect(find.byKey(const ValueKey('admin-talk-input')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-panel-5')), findsNothing);
    },
  );

  testWidgets('a mock still downloading shows the normal file row in Talk', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    h.transfer.receiveHold = Completer<Result<String>>();
    await h.run(tester, () async {
      unawaited(
        h.ctrl.ingest([
          mockItem('f1', 12, 'Login screen', hex1),
        ], bridgeUid: bridge),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    await tapTab(tester, 'Talk');
    await tester.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AdminFileRow), findsOneWidget);
    final mockRow = find.byKey(const ValueKey('admin-mock-row-f1'));
    expect(mockRow, findsNothing);
    await h.run(tester, () async {
      h.transfer.receiveHold!.complete(const Ok('/tmp/in/a.zip'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(mockRow, findsOneWidget);
  });

  testWidgets('an open that times out shows the error', (tester) async {
    final h = _Host();
    await mount(tester, h);
    h.openWith = (p) async => throw TimeoutException('open');
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, l.adminMockTab);
    await tester.tap(row('f1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(l.adminPreviewError), findsOneWidget);
  });

  // E2: the sheets are English under a Turkish app. The texts a sheet adds are
  // collected in a Turkish and an English run and must be the same.
  final seen = <String, Set<String>>{};

  Future<Set<String>> deleteSheetTexts(WidgetTester tester, Locale loc) async {
    final h = _Host();
    await mountRoute(tester, h, loc);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, l.adminMockTab);
    final before = shownTexts();
    await tester.longPress(row('f1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-mock-delete')), findsOneWidget);
    final added = shownTexts().difference(before);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    return added;
  }

  Future<Set<String>> chatSheetTexts(WidgetTester tester, Locale loc) async {
    final h = _Host();
    await mountRoute(tester, h, loc);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, l.adminMockTab);
    await tester.tap(row('f1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final before = shownTexts();
    await tester.tap(find.byKey(const ValueKey('admin-preview-chat')));
    await tester.pumpAndSettle();
    final added = shownTexts().difference(before);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    return added;
  }

  testWidgets('delete sheet, Turkish app', (tester) async {
    seen['del-tr'] = await deleteSheetTexts(tester, const Locale('tr'));
  });
  testWidgets('delete sheet, English app', (tester) async {
    seen['del-en'] = await deleteSheetTexts(tester, const Locale('en'));
  });
  testWidgets('the mock delete sheet is English under a Turkish app', (
    tester,
  ) async {
    expect(seen['del-en'], isNotEmpty);
    expect(seen['del-tr'], equals(seen['del-en']));
  });
  testWidgets('viewer Talk sheet, Turkish app', (tester) async {
    seen['chat-tr'] = await chatSheetTexts(tester, const Locale('tr'));
  });
  testWidgets('viewer Talk sheet, English app', (tester) async {
    seen['chat-en'] = await chatSheetTexts(tester, const Locale('en'));
  });
  testWidgets('the viewer Talk sheet is English under a Turkish app', (
    tester,
  ) async {
    expect(seen['chat-en'], isNotEmpty);
    expect(seen['chat-tr'], equals(seen['chat-en']));
  });
}
