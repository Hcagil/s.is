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
  scene('a newer version reloads the open mock and says Mock updated', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await add(tester, h, mockItem('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    expect(h.opened, ['/tmp/in/a.zip', '/tmp/in/b.zip']);
    expect(
      find.text('view http://127.0.0.1:4321/t1/index.html'),
      findsOneWidget,
    );
    expect(
      find.descendant(of: notice(), matching: find.text(l.adminMockUpdated)),
      findsOneWidget,
    );
  });

  scene('the new version replaces the old one under the same number', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await add(tester, h, mockItem('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    final ids = h.container
        .read(adminFilesProvider)
        .where((e) => e.mock == 12)
        .map((e) => e.id)
        .toList();
    expect(ids, ['f2']);
    expect(h.transfer.deletedFiles, contains('/tmp/in/a.zip'));
  });

  scene('a broken full update keeps the old version open', (tester) async {
    final h = _Host();
    h.updater.full = false;
    await openMock(tester, h);
    await add(tester, h, mockItem('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    expect(h.opened, ['/tmp/in/a.zip']);
    expect(
      find.text('view http://127.0.0.1:4321/t0/index.html'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: notice(),
        matching: find.text(l.adminMockUpdateFailed),
      ),
      findsOneWidget,
    );
    expect(h.handles.single.closes, 0);
    final ids = h.container
        .read(adminFilesProvider)
        .where((e) => e.mock == 12)
        .map((e) => e.id)
        .toList();
    expect(ids, ['f1']);
  });

  scene('a delta that cannot merge keeps the old version open', (tester) async {
    final h = _Host();
    h.updater.merged = null;
    await openMock(tester, h);
    await add(
      tester,
      h,
      mockItem('f2', 12, hex2, version: 2, base: 'a' * 64),
      '/tmp/in/b.zip',
    );
    expect(h.updater.mergeCalls, ['/tmp/in/b.zip']);
    expect(h.opened, ['/tmp/in/a.zip']);
    expect(
      find.descendant(
        of: notice(),
        matching: find.text(l.adminMockUpdateFailed),
      ),
      findsOneWidget,
    );
    expect(h.handles.single.closes, 0);
  });

  scene('a delta that merges reloads with the merged set', (tester) async {
    final h = _Host();
    h.updater.merged = '/tmp/in/m.zip';
    await openMock(tester, h);
    await add(
      tester,
      h,
      mockItem('f2', 12, hex2, version: 2, base: 'a' * 64),
      '/tmp/in/b.zip',
    );
    expect(h.opened.last, '/tmp/in/m.zip');
    expect(
      find.descendant(of: notice(), matching: find.text(l.adminMockUpdated)),
      findsOneWidget,
    );
    expect(h.transfer.deletedFiles, contains('/tmp/in/b.zip'));
  });

  scene('an equal or lower version is ignored silently', (tester) async {
    final h = _Host();
    await openMock(tester, h, version: 2);
    await add(tester, h, mockItem('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    await add(tester, h, mockItem('f3', 12, hex3, version: 1), '/tmp/in/c.zip');
    expect(h.opened, ['/tmp/in/a.zip']);
    expect(notice(), findsNothing);
    final ids = h.container
        .read(adminFilesProvider)
        .where((e) => e.mock == 12)
        .map((e) => e.id)
        .toList();
    expect(ids, ['f1']);
  });

  scene('an equal or lower delta version is ignored silently', (tester) async {
    final h = _Host();
    await openMock(tester, h, version: 2);
    h.updater.merged = '/tmp/in/m.zip';
    await add(
      tester,
      h,
      mockItem('f2', 12, hex2, version: 2, base: 'a' * 64),
      '/tmp/in/b.zip',
    );
    await add(
      tester,
      h,
      mockItem('f3', 12, hex3, version: 1, base: 'a' * 64),
      '/tmp/in/c.zip',
    );
    expect(h.opened, ['/tmp/in/a.zip']);
    expect(notice(), findsNothing);
  });

  // Helper to find the bottom sheet
  Finder sheet() => find.byType(BottomSheet);
  Future<void> openChat(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('admin-preview-chat')));
    await t.pumpAndSettle();
  }

  scene(
    'Talk opens the mock conversation in a half-screen sheet titled Mock-M-NNNNN: name',
    (tester) async {
      final h = _Host();
      await openMock(tester, h);
      await openChat(tester);
      expect(sheet(), findsOneWidget);
      expect(
        find.descendant(
          of: sheet(),
          matching: find.textContaining('Mock\u2011M\u201100012'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: sheet(),
          matching: find.textContaining('Login screen'),
        ),
        findsWidgets,
      );
      final hgt = tester.getSize(sheet()).height;
      final screen = tester.getSize(find.byType(MaterialApp)).height;
      expect(hgt, greaterThan(screen * 0.4));
      expect(hgt, lessThan(screen * 0.6));
    },
  );

  scene('the sheet shows the conversation and sends from it', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);
    await tester.dragUntilVisible(
      find.descendant(of: sheet(), matching: find.text('hello m1')),
      find
          .descendant(
            of: sheet(),
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
            ),
          )
          .first,
      const Offset(0, 200),
    );
    expect(
      find.descendant(of: sheet(), matching: find.text('hello m1')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('admin-talk-input')),
      'from the mock',
    );
    await tester.tap(find.byKey(const ValueKey('admin-talk-send')));
    await h.run(
      tester,
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(h.repo.sent.last['text'], 'from the mock');
  });

  scene('a typed draft is kept when the sheet closes and reopens', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);
    await tester.enterText(
      find.byKey(const ValueKey('admin-talk-input')),
      'half typed',
    );
    await tester.pump();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(sheet(), findsNothing);
    await openChat(tester);
    expect(find.text('half typed'), findsOneWidget);
  });

  scene('closing the sheet returns to the mock as it was', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(sheet(), findsNothing);
    expect(
      find.text('view http://127.0.0.1:4321/t0/index.html'),
      findsOneWidget,
    );
    expect(h.handles.single.closes, 0);
    expect(h.opened, ['/tmp/in/a.zip']);
  });

  scene('background with the sheet open drops the sheet and closes the mock', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(sheet(), findsNothing);
    expect(find.text('view http://127.0.0.1:4321/t0/index.html'), findsNothing);
    expect(find.text('below'), findsOneWidget);
    expect(h.handles.single.closes, 1);
  });

  scene('hidden with the sheet open drops the sheet and closes the mock', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await openChat(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(sheet(), findsNothing);
    expect(find.text('view http://127.0.0.1:4321/t0/index.html'), findsNothing);
    expect(find.text('below'), findsOneWidget);
    expect(h.handles.single.closes, 1);
  });
}
