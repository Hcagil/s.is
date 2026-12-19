import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/data/preview_session.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';
import 'package:sis/l10n/app_localizations.dart';
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import '../../../support/file_fakes.dart';
import '../../../support/preview_zip.dart';
import '../../../support/preview_fixture.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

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
          return handle;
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
  late PreviewHandle handle;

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

Future<void> backgroundCase(
  WidgetTester tester,
  AppLifecycleState state,
) async {
  late Directory tmp;
  late String zipPath;
  final host = _Host();

  // Prepare preview zip and open preview session
  await tester.runAsync(() async {
    tmp = await Directory.systemTemp.createTemp('pvseam_');
    await Directory('${tmp.path}/admin_files/in').create(recursive: true);
    zipPath = '${tmp.path}/admin_files/in/mock.zip';
    await File(zipPath).writeAsBytes(pzBuild(previewFixtureEntries()));
    host.handle = await PreviewSession.open(zipPath, root: () async => tmp);
  });
  addTearDown(
    () => tester.runAsync(() async {
      await host.handle.close();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    }),
  );
  host.transfer.receiveResult = Ok(zipPath);
  await host.run(tester, () async {
    await host.seedBridge();
    await host.ctrl.ingest([previewItem('f1')], bridgeUid: bridge);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  // Pump preview widget
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: host.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('below')),
      ),
    ),
  );
  await tester.pump();
  addTearDown(host.container.dispose);

  // Show preview
  showAdminPreview(tester.element(find.text('below')), 'f1');
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));

  expect(host.opened, [zipPath]);
  expect(find.text('view ${host.handle.entryUri}'), findsOneWidget);
  final port = host.handle.entryUri.port;
  final viewDir = Directory('${tmp.path}/admin_files/view');
  expect(viewDir.listSync().length, 1);

  // Simulate lifecycle change
  await tester.runAsync(() async {
    tester.binding.handleAppLifecycleStateChanged(state);
    final sw = Stopwatch()..start();
    var gone = false;
    while (sw.elapsed < const Duration(seconds: 3)) {
      final noFolder = !viewDir.existsSync() || viewDir.listSync().isEmpty;
      if (noFolder && await refused(port)) {
        gone = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(gone, isTrue,
        reason:
            'server still answering or folder still there with no frame pumped');
  });

  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(find.text('below'), findsOneWidget);
  expect(find.textContaining('view '), findsNothing);

  addTearDown(() =>
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
}

Future<bool> refused(int port) async {
  try {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 1),
    );
    socket.destroy();
    return false;
  } on SocketException {
    return true;
  }
}

void main() {
  testWidgets(
      'paused closes the preview at once: server refuses, folder gone, no frame',
      (tester) async {
    await backgroundCase(tester, AppLifecycleState.paused);
  });

  testWidgets(
      'hidden closes the preview at once: server refuses, folder gone, no frame',
      (tester) async {
    await backgroundCase(tester, AppLifecycleState.hidden);
  });
}
