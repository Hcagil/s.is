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
const hex4 = '44444444444444444444444444444444';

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
  await pumpApp(t, h);
}

Future<void> tapTab(WidgetTester t, String label) async {
  final item = find.descendant(
    of: find.byKey(const ValueKey('admin-bottom-bar')),
    matching: find.text(label),
  );
  // the bar shows 5 buttons; the 6th (Mock) is reached by scrolling the row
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
  _Host({MemoryAdminFileStore? store, this.nowS = testNowSeconds})
    : store = store ?? MemoryAdminFileStore() {
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(nowS * 1000, isUtc: true),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(this.store),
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
  final MemoryAdminFileStore store;
  int nowS;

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
        snapRow(1, 1, cursor: 5, items: [dash, convItem('c1'), convItem('c2')]),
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

Future<void> pumpApp(
  WidgetTester t,
  _Host h, {
  Locale locale = const Locale('en'),
}) async {
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        locale: locale,
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AdminPanelsScreen(),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> openConv(WidgetTester t, String id) async {
  await tapTab(t, 'Talk');
  await t.tap(find.byKey(ValueKey('admin-conv-tile-$id')));
  await t.pumpAndSettle();
}

Future<void> replaceOld(WidgetTester t, _Host h) async {
  await addMock(t, h, mockItem('f1', 5, 'Old login', hex1), '/tmp/in/a.zip');
  h.nowS += 86400;
  await addMock(t, h, mockItem('f3', 5, 'New login', hex3), '/tmp/in/c.zip');
}

const replacedEn = 'Replaced by a newer version';
const openEn = 'Open the newest version of Old login';

void main() {
  testWidgets(
    'C1 replaced card shows its name and the replaced line, no retry',
    (tester) async {
      final h = _Host();
      await mount(tester, h);
      await replaceOld(tester, h);
      await openConv(tester, 'c1');
      expect(find.textContaining('Old login'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('admin-mock-row-f1')),
          matching: find.textContaining('Mock\u2011M\u201100005'),
        ),
        findsOneWidget,
      );
      expect(find.text(replacedEn), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(find.byType(AdminFileRow), findsNothing);
    },
  );

  testWidgets('C6 the card shows only in its own conversation', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await openConv(tester, 'c2');
    expect(find.text(replacedEn), findsNothing);
  });

  testWidgets('C3 the card is a button labelled open the newest version', (
    tester,
  ) async {
    final sem = tester.ensureSemantics();
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await openConv(tester, 'c1');
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('^$openEn'))),
      isSemantics(isButton: true),
    );
    sem.dispose();
  });

  testWidgets('C2 Turkish texts and label', (tester) async {
    final sem = tester.ensureSemantics();
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await openConv(tester, 'c1');
    await pumpApp(tester, h, locale: const Locale('tr'));
    expect(find.text('Daha yeni bir sürümle değiştirildi'), findsOneWidget);
    expect(find.textContaining('İndirilemedi'), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(
      tester.getSemantics(
        find.bySemanticsLabel(
          RegExp("^Old login adlı mock'un en yeni sürümünü aç"),
        ),
      ),
      isSemantics(isButton: true),
    );
    sem.dispose();
  });

  testWidgets('C4 tapping the card opens the newest same-number mock', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    h.nowS += 86400;
    await addMock(tester, h, mockItem('f4', 7, 'Other', hex4), '/tmp/in/d.zip');
    await openConv(tester, 'c1');
    await tester.tap(find.text(replacedEn));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(h.opened, ['/tmp/in/c.zip']);
    await tester.tap(find.text(l.adminPreviewClose));
    await tester.pumpAndSettle();
    expect(find.text(l.adminPreviewClose), findsNothing);
    expect(find.text(replacedEn), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-input')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-panel-5')), findsNothing);
  });

  testWidgets('C5 with no ready same-number mock the tap does nothing', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await tapTab(tester, l.adminMockTab);
    await tester.longPress(row('f3'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-mock-delete')));
    await tester.pumpAndSettle();
    await openConv(tester, 'c1');
    expect(find.text(replacedEn), findsOneWidget);
    await tester.tap(find.text(replacedEn));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(h.opened, isEmpty);
    expect(find.byKey(const ValueKey('admin-panel-5')), findsNothing);
  });

  testWidgets('C5b a same-number mock still downloading is not opened', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await tapTab(tester, l.adminMockTab);
    await tester.longPress(row('f3'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-mock-delete')));
    await tester.pumpAndSettle();
    h.nowS += 86400;
    h.transfer.receiveHold = Completer<Result<String>>();
    await h.run(tester, () async {
      unawaited(
        h.ctrl.ingest([
          mockItem('f5', 5, 'Newer login', hex2),
        ], bridgeUid: bridge),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tapTab(tester, 'Talk');
    await tester.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(replacedEn), findsOneWidget);
    await tester.tap(find.text(replacedEn));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(h.opened, isEmpty);
    expect(find.byKey(const ValueKey('admin-panel-5')), findsNothing);
    await h.run(tester, () async {
      h.transfer.receiveHold!.complete(const Ok('/tmp/in/e.zip'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  });

  testWidgets('C7a after a restart within 7 days the card is still there', (
    tester,
  ) async {
    final store = MemoryAdminFileStore();
    final h1 = _Host(store: store);
    await mount(tester, h1);
    await replaceOld(tester, h1);
    final h2 = _Host(store: store, nowS: h1.nowS + 604800 - 1000);
    await mount(tester, h2);
    await openConv(tester, 'c1');
    expect(find.text(replacedEn), findsOneWidget);
  });

  testWidgets('C7b after 7 days the card is gone', (tester) async {
    final store = MemoryAdminFileStore();
    final h1 = _Host(store: store);
    await mount(tester, h1);
    await replaceOld(tester, h1);
    final h2 = _Host(store: store, nowS: h1.nowS + 604800 + 100);
    await mount(tester, h2);
    await openConv(tester, 'c1');
    expect(find.text(replacedEn), findsNothing);
  });

  testWidgets('C8 wipe removes the card', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await h.run(tester, h.ctrl.wipe);
    await tester.pumpAndSettle();
    await openConv(tester, 'c1');
    expect(find.text(replacedEn), findsNothing);
  });

  testWidgets('C9 ingesting the replaced push again adds nothing', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    h.transfer.receives.clear();
    await h.run(tester, () async {
      await h.ctrl.ingest([
        mockItem('f1', 5, 'Old login', hex1),
      ], bridgeUid: bridge);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(
      h.transfer.receives.where((r) => r.p.path == '$bridge/$hex1'),
      isEmpty,
    );
    await openConv(tester, 'c1');
    expect(find.text(replacedEn), findsOneWidget);
    await tapTab(tester, l.adminMockTab);
    expect(row('f1'), findsNothing);
    expect(row('f3'), findsOneWidget);
  });

  testWidgets('C10 press and hold on a replaced card shows no menu', (
    tester,
  ) async {
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await openConv(tester, 'c1');
    expect(find.text(replacedEn), findsOneWidget);
    await tester.longPress(find.text(replacedEn));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-file-menu-share')), findsNothing);
    expect(find.byKey(const ValueKey('admin-file-menu-save')), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byKey(const ValueKey('admin-panel-5')), findsNothing);
    expect(find.text(replacedEn), findsOneWidget);
  });

  testWidgets('C11 a replaced card has ONE screen-reader label', (
    WidgetTester tester,
  ) async {
    // 2-space indentation inside main()
    final sem = tester.ensureSemantics();
    final h = _Host();
    await mount(tester, h);
    await replaceOld(tester, h);
    await openConv(tester, 'c1');
    expect(
      find.bySemanticsLabel(RegExp('^Open the newest version of Old login')),
      findsOneWidget,
    );
    // only the newest mock's own node remains, the replaced card adds none
    expect(find.bySemanticsLabel(RegExp('Open Mock-M-00005')), findsOneWidget);
    sem.dispose();
  });

  testWidgets('C12 an unreplaced card keeps its open node', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(
      tester,
      h,
      mockItem('f3', 5, 'New login', hex3),
      '/tmp/in/c.zip',
    );
    await openConv(tester, 'c1');
    final sem = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp('Open Mock-M-00005')), findsWidgets);
    expect(
      find.bySemanticsLabel(RegExp('^Open the newest version')),
      findsNothing,
    );
    sem.dispose();
  });
}
