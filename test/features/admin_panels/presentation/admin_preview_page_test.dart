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

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import '../../../support/file_fakes.dart';

import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

const bridge = '11111111-2222-4333-8444-555555555555';

AdminItem previewItem(String id) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(name: 'mock.zip', mime: 'application/zip').toJson(),
    'view': 'preview',
    'mock': 12,
    'mockName': 'Login screen',
    'kind': 'file',
    'v': 1,
  },
);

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
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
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

  Future<void> run(WidgetTester tester, Future<void> Function() body) async {
    await tester.runAsync(body);
    await tester.pump();
  }
}

Future<void> mountAndOpen(
  WidgetTester tester,
  _Host host, {
  bool mark = true,
  bool gate = true,
  String id = 'f1',
  Locale locale = const Locale('en'),
}) async {
  host.transfer.receiveResult = const Ok('/tmp/in/mock.zip');
  await host.run(tester, () async {
    if (gate) await host.seedBridge();
    await host.ctrl.ingest([
      mark ? previewItem('f1') : plainItem('f1'),
    ], bridgeUid: bridge);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  addTearDown(host.container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: host.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('below')),
      ),
    ),
  );
  await tester.pump();
  showAdminPreview(tester.element(find.text('below')), id);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

AdminItem plainItem(String id) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(name: 'mock.zip', mime: 'application/zip').toJson(),
    'kind': 'file',
    'v': 1,
  },
);

void expectClosedOnce(WidgetTester tester, _Host host) {
  expect(host.handle.closes, 1);
  expect(find.text('below'), findsOneWidget);
  expect(find.textContaining('view http'), findsNothing);
  expect(find.text('Close'), findsNothing);
}

void main() {
  testWidgets('the mock viewer is English under a Turkish app', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host, locale: const Locale('tr'));
    expect(find.text('Close'), findsOneWidget);
    expect(find.text('Kapat'), findsNothing);
  });

  testWidgets(
    'a marked ready down file opens: opener gets the local path, view gets the entry url',
    (tester) async {
      final host = _Host();
      await mountAndOpen(tester, host);
      expect(host.opened, ['/tmp/in/mock.zip']);
      expect(
        find.text('view http://127.0.0.1:4321/t0k/index.html'),
        findsOneWidget,
      );
      expect(host.handle.closes, 0);
    },
  );

  testWidgets('Close closes the handle and pops once', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expectClosedOnce(tester, host);
  });

  testWidgets('system back does the same cleanup', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expectClosedOnce(tester, host);
  });

  testWidgets('paused, then hidden, then lock: one close and one pop', (
    tester,
  ) async {
    final host = _Host();
    await mountAndOpen(tester, host);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    host.container.read(adminPanelsProvider.notifier).lock();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expectClosedOnce(tester, host);
  });

  testWidgets('paused closes the handle before any frame', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await Future<void>.value();
    expect(host.handle.closes, 1);
    await tester.pumpAndSettle();
    expectClosedOnce(tester, host);
  });

  testWidgets('the gate leaving ready closes it', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host);
    host.container.read(adminPanelsProvider.notifier).lock();
    await tester.pumpAndSettle();
    expectClosedOnce(tester, host);
  });

  testWidgets('a server failure closes the viewer', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host);
    host.handle.failedC.complete();
    await tester.pumpAndSettle();
    expectClosedOnce(tester, host);
  });

  testWidgets('a file without the preview mark is not opened', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host, mark: false);
    expect(host.opened, isEmpty);
    expect(
      find.text(
        'This preview could not be opened. Close it and open it again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('an unknown entry id is not opened', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host, id: 'nope');
    expect(host.opened, isEmpty);
    expect(
      find.text(
        'This preview could not be opened. Close it and open it again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('outside unlocked panels it is not opened', (tester) async {
    final host = _Host();
    await mountAndOpen(tester, host, gate: false);
    expect(host.opened, isEmpty);
    expect(
      find.text(
        'This preview could not be opened. Close it and open it again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a refused bundle shows the error', (tester) async {
    final host = _Host();
    host.openWith = (_) async =>
        throw const PreviewRefused(PreviewRefusal.badZip);
    await mountAndOpen(tester, host);
    expect(
      find.text(
        'This preview could not be opened. Close it and open it again.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('view http'), findsNothing);
  });

  testWidgets('a handle that arrives after Close is closed too', (
    tester,
  ) async {
    final host = _Host();
    final gate = Completer<PreviewHandle>();
    host.openWith = (_) => gate.future;
    await mountAndOpen(tester, host);
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    gate.complete(host.handle);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(host.handle.closes, 1);
    expect(find.text('below'), findsOneWidget);
  });
}
