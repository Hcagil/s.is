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
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/domain/admin_seen_store.dart';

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

AdminItem mockItem(String id, int n, String name, String hex, {int? version}) =>
    AdminItem(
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
        'version': ?version,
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
  _Host({MemoryAdminSeenStore? seen, MemoryAdminFileStore? files})
    : seen = seen ?? MemoryAdminSeenStore(),
      files = files ?? MemoryAdminFileStore() {
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(nowS * 1000, isUtc: true),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(this.files),
        adminSeenStoreProvider.overrideWithValue(this.seen),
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
  final MemoryAdminSeenStore seen;
  final MemoryAdminFileStore files;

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

Future<void> showMockButton(WidgetTester t) async {
  await t.dragUntilVisible(
    find.byKey(const ValueKey('admin-bar-5')),
    find.byKey(const ValueKey('admin-bottom-bar')),
    const Offset(-150, 0),
  );
}

Finder countBadge(WidgetTester t) => find.descendant(
  of: find.byKey(const ValueKey('admin-bar-5')),
  matching: find.byType(Badge),
);

void main() {
  testWidgets(
    'MARKS 1+2: a new mock is not seen and the Mock button shows the count',
    (tester) async {
      final h = _Host();
      await mount(tester, h);
      await showMockButton(tester);
      expect(countBadge(tester), findsNothing);

      await addMock(
        tester,
        h,
        mockItem('f1', 12, 'Login screen', hex1),
        '/tmp/in/a.zip',
      );
      await showMockButton(tester);
      expect(countBadge(tester), findsOneWidget);
      expect(
        find.descendant(of: countBadge(tester), matching: find.text('1')),
        findsOneWidget,
      );

      await addMock(
        tester,
        h,
        mockItem('f2', 13, 'Other', hex2),
        '/tmp/in/b.zip',
      );
      await showMockButton(tester);
      expect(
        find.descendant(of: countBadge(tester), matching: find.text('2')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'RAW a mock name shows plain words on the list, the preview and its chat',
    (tester) async {
      const raw = 'Big **Login** `v2` snake_case 3 * 4';
      const plain = 'Big Login v2 snake_case 3 * 4';
      void check(String where) {
        expect(
          find.textContaining(plain, findRichText: true),
          findsWidgets,
          reason: where,
        );
        expect(
          find.textContaining('**', findRichText: true),
          findsNothing,
          reason: where,
        );
        expect(
          find.textContaining('`', findRichText: true),
          findsNothing,
          reason: where,
        );
      }

      final h = _Host();
      await mount(tester, h);
      await addMock(tester, h, mockItem('f1', 12, raw, hex1), '/tmp/in/a.zip');
      await showMockButton(tester);
      await tester.tap(find.byKey(const ValueKey('admin-bar-5')));
      await tester.pumpAndSettle();
      check('list');
      await tester.tap(row('f1'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('admin-preview-chat')), findsOneWidget);
      expect(
        find.textContaining('**', findRichText: true),
        findsNothing,
        reason: 'preview',
      );
      expect(
        find.textContaining('`', findRichText: true),
        findsNothing,
        reason: 'preview',
      );
      await tester.tap(find.byKey(const ValueKey('admin-preview-chat')));
      await tester.pumpAndSettle();
      check('preview chat sheet');
    },
  );

  testWidgets('MARKS 3: a not-seen row shows a dot', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await addMock(
      tester,
      h,
      mockItem('f2', 13, 'Other', hex2),
      '/tmp/in/b.zip',
    );
    await tapTab(tester, l.adminMockTab);
    expect(find.byKey(const ValueKey('admin-mock-dot-f1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-mock-dot-f2')), findsOneWidget);
  });

  testWidgets('MARKS 4: opening a mock removes its dot and lowers the count', (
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
    await addMock(
      tester,
      h,
      mockItem('f2', 13, 'Other', hex2),
      '/tmp/in/b.zip',
    );
    await tapTab(tester, l.adminMockTab);
    await tester.tap(row('f1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(l.adminPreviewClose));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-mock-dot-f1')), findsNothing);
    expect(find.byKey(const ValueKey('admin-mock-dot-f2')), findsOneWidget);
    await showMockButton(tester);
    expect(
      find.descendant(of: countBadge(tester), matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('MARKS 1: a new version of a seen mock is not seen again', (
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
    await tester.tap(row('f1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(l.adminPreviewClose));
    await tester.pumpAndSettle();

    expect(countBadge(tester), findsNothing);

    await addMock(
      tester,
      h,
      mockItem('f2', 12, 'Login screen', hex2, version: 2),
      '/tmp/in/b.zip',
    );
    await tapTab(tester, l.adminMockTab);
    expect(find.byKey(const ValueKey('admin-mock-dot-f2')), findsOneWidget);
    await showMockButton(tester);
    expect(
      find.descendant(of: countBadge(tester), matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('MARKS 5: a failed update marks nothing', (tester) async {
    final h = _Host();
    h.transfer.receiveResult = const Err(NetworkFailure('x'));
    await mount(tester, h);
    await h.run(tester, () async {
      await h.ctrl.ingest([
        mockItem('f1', 12, 'Login screen', hex1),
      ], bridgeUid: bridge);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    await showMockButton(tester);
    expect(countBadge(tester), findsNothing);

    await tapTab(tester, l.adminMockTab);
    expect(find.byKey(const ValueKey('admin-mock-dot-f1')), findsNothing);
  });

  testWidgets('LABELS: every mock number reads Mock-M-00012', (tester) async {
    final h = _Host();
    await mount(tester, h);
    await addMock(
      tester,
      h,
      mockItem('f1', 12, 'Login screen', hex1),
      '/tmp/in/a.zip',
    );
    await tapTab(tester, l.adminMockTab);
    expect(find.textContaining('Mock\u2011M\u201100012'), findsOneWidget);
  });

  testWidgets(
    'BUTTON: Open mock under the preview message in Talk opens that mock',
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
      final openBtn = find.byKey(const ValueKey('admin-mock-open-f1'));
      expect(openBtn, findsOneWidget);
      expect(
        find
                .descendant(of: openBtn, matching: find.byType(FilledButton))
                .evaluate()
                .isNotEmpty ||
            tester.widget(openBtn) is FilledButton,
        isTrue,
      );
      await tester.tap(openBtn);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(h.opened, ['/tmp/in/a.zip']);
    },
  );

  // MARKS 7: what was seen stays seen after closing and reopening the app
  testWidgets(
    'MARKS 7: what was seen stays seen after closing and reopening the app',
    (tester) async {
      final h1 = _Host();
      await mount(tester, h1);
      await addMock(
        tester,
        h1,
        mockItem('f1', 12, 'Login screen', hex1),
        '/tmp/in/a.zip',
      );
      await addMock(
        tester,
        h1,
        mockItem('f2', 13, 'Other', hex2),
        '/tmp/in/b.zip',
      );
      await tapTab(tester, l.adminMockTab);
      await tester.tap(row('f1'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(l.adminPreviewClose));
      await tester.pumpAndSettle();

      // close the app (no manual dispose)
      await tester.pumpWidget(const SizedBox());

      // reopen with same stores
      final h2 = _Host(seen: h1.seen, files: h1.files);
      await mount(tester, h2);
      await addMock(
        tester,
        h2,
        mockItem('f1', 12, 'Login screen', hex1),
        '/tmp/in/a.zip',
      );
      await addMock(
        tester,
        h2,
        mockItem('f2', 13, 'Other', hex2),
        '/tmp/in/b.zip',
      );
      await tapTab(tester, l.adminMockTab);
      expect(find.byKey(const ValueKey('admin-mock-dot-f1')), findsNothing);
      expect(find.byKey(const ValueKey('admin-mock-dot-f2')), findsOneWidget);
      await showMockButton(tester);
      expect(
        find.descendant(of: countBadge(tester), matching: find.text('1')),
        findsOneWidget,
      );
    },
  );
}
