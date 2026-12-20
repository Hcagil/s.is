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
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/domain/mock_update.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';

import '../../../support/spy_admin_draft_store.dart';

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

AdminItem talkMsg(String conv, String id) => AdminItem(
  id: 'm:$id',
  kind: 'talk',
  seq: 2,
  removed: false,
  fields: {
    'id': id,
    'at': 1000,
    'from': 'manager',
    'text': 'hello $id',
    'conv': conv,
  },
);

AdminItem mockItem(
  String id,
  int n,
  String hex, {
  int? version,
  String? base,
}) => AdminItem(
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
    ).toJson(),
    'view': 'preview',
    'mock': n,
    'mockName': 'Login screen',
    'version': ?version,
    'base': ?base,
    'kind': 'file',
    'v': 1,
  },
);

class _FakeUpdater implements MockUpdater {
  bool full = true;
  String? merged;
  final fullCalls = <String>[];
  final mergeCalls = <String>[];

  @override
  Future<bool> checkFull(String zipPath) async {
    fullCalls.add(zipPath);
    return full;
  }

  @override
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  }) async {
    mergeCalls.add(deltaZip);
    return merged;
  }
}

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
        mockUpdaterProvider.overrideWithValue(updater),
        adminDraftStoreProvider.overrideWithValue(SpyAdminDraftStore()),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
    openWith = (p) async {
      final x = _FakeHandle(
        Uri.parse('http://127.0.0.1:4321/t${handles.length}/index.html'),
      );
      handles.add(x);
      return x;
    };
  }

  final repo = FakeAdminRepository();
  final transfer = FakeAdminFileTransfer();
  final devices = DeviceFilesFake();
  late final ProviderContainer container;
  AdminFilesController get ctrl => container.read(adminFilesProvider.notifier);
  final opened = <String>[];
  final updater = _FakeUpdater();
  final handles = <_FakeHandle>[];
  late _FakeHandle handle = _FakeHandle(
    Uri.parse('http://127.0.0.1:4321/t0/index.html'),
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
        snapRow(
          1,
          1,
          cursor: 5,
          items: [dash, convItem('c1'), talkMsg('c1', 'm1')],
        ),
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

Future<void> add(
  WidgetTester t,
  _Host h,
  AdminItem item,
  String localPath,
) async {
  h.transfer.receiveResult = Ok(localPath);
  await h.run(t, () async {
    await h.ctrl.ingest([item], bridgeUid: bridge);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

Future<void> openMock(WidgetTester t, _Host h, {int version = 1}) async {
  await h.run(t, h.seedBridge);
  addTearDown(h.container.dispose);
  await add(t, h, mockItem('f1', 12, hex1, version: version), '/tmp/in/a.zip');
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('below')),
      ),
    ),
  );
  await t.pump();
  showAdminPreview(t.element(find.text('below')), 'f1');
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

Finder notice() => find.byKey(const ValueKey('admin-preview-notice'));

final l = lookupAppLocalizations(const Locale('en'));

void scene(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}

void main() {
  Finder sheet() => find.byType(BottomSheet);
  Future<void> openChat(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('admin-preview-chat')));
    await t.pumpAndSettle();
  }

  final pageText = 'view http://127.0.0.1:4321/t0/index.html';

  scene('with the picker hold a pause keeps the sheet and the mock open', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);
    h.container.read(adminPanelsProvider.notifier).holdForPicker(true);
    await tester.pump();

    Future<void> down() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
    }

    Future<void> up() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    await down();
    await tester.pumpAndSettle();
    expect(sheet(), findsOneWidget);
    expect(find.text(pageText), findsOneWidget);
    expect(h.handles.single.closes, 0);

    await up();
    h.container.read(adminPanelsProvider.notifier).setForeground(true);
    await tester.pump();
    h.container.read(adminPanelsProvider.notifier).holdForPicker(false);
    await tester.pumpAndSettle();
    expect(sheet(), findsOneWidget);
    expect(find.text(pageText), findsOneWidget);
    expect(h.handles.single.closes, 0);
    h.container.read(adminPanelsProvider.notifier).setForeground(false);
    await tester.pump(const Duration(seconds: 6));
  });

  scene('without a hold a pause still closes both', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(sheet(), findsNothing);
    expect(find.text(pageText), findsNothing);
    expect(find.text('below'), findsOneWidget);
    expect(h.handles.single.closes, 1);
  });

  scene('with the hold, a lock still closes the page', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);

    h.container.read(adminPanelsProvider.notifier).holdForPicker(true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pumpAndSettle();

    h.container.read(adminPanelsProvider.notifier).holdForPicker(false);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text(pageText), findsNothing);
    expect(find.text('below'), findsOneWidget);
  });
}
