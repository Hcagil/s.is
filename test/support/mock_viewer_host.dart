import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/domain/mock_update.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';

import 'spy_admin_draft_store.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'file_fakes.dart';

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
  String? conv = 'c1',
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
      conv: conv,
    ).toJson(),
    'view': 'preview',
    'mock': n,
    'mockName': 'Login screen',
    'version': ?version,
    'kind': 'file',
    'v': 1,
  },
);

class ViewerUpdaterFake implements MockUpdater {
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

class ViewerHandleFake implements PreviewHandle {
  ViewerHandleFake(this.entryUri);
  @override
  final Uri entryUri;
  final failedC = Completer<void>();
  int closes = 0;
  @override
  Future<void> get failed => failedC.future;
  @override
  Future<void> close() async => closes++;
}

class SlowSendRepo extends FakeAdminRepository {
  Completer<void>? hold;
  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final h = hold;
    if (h != null) await h.future;
    return super.send(message);
  }
}

class ViewerHost {
  ViewerHost({List<Override> extra = const []}) {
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
        adminDraftStoreProvider.overrideWithValue(drafts),
        ...extra,
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
    openWith = (p) async {
      final x = ViewerHandleFake(
        Uri.parse('http://127.0.0.1:4321/t${handles.length}/index.html'),
      );
      handles.add(x);
      return x;
    };
  }

  final drafts = SpyAdminDraftStore();
  final repo = SlowSendRepo();
  final transfer = FakeAdminFileTransfer();
  final devices = DeviceFilesFake();
  late final ProviderContainer container;
  AdminFilesController get ctrl => container.read(adminFilesProvider.notifier);
  final opened = <String>[];
  final updater = ViewerUpdaterFake();
  final handles = <ViewerHandleFake>[];
  late ViewerHandleFake handle = ViewerHandleFake(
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
  ViewerHost h,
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

Future<void> openMock(
  WidgetTester t,
  ViewerHost h, {
  int? version = 1,
  String? conv = 'c1',
}) async {
  await h.run(t, h.seedBridge);
  addTearDown(h.container.dispose);
  await add(
    t,
    h,
    mockItem('f1', 12, hex1, version: version, conv: conv),
    '/tmp/in/a.zip',
  );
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

Finder approve = find.byKey(const ValueKey('admin-preview-approve'));
Finder approved = find.byKey(const ValueKey('admin-preview-approved'));
Finder chat = find.byKey(const ValueKey('admin-preview-chat'));

List<Object?> approvals(ViewerHost h) => h.repo.sent
    .map((m) => m['text'])
    .where((t) => t is String && t.startsWith('Approved'))
    .toList();

Future<void> tapApprove(WidgetTester t, ViewerHost h) async {
  await t.tap(approve);
  await h.run(t, () => Future<void>.delayed(const Duration(milliseconds: 100)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// Approve closed the viewer; the page under it is in front.
Future<void> closed(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1));
  expect(find.textContaining('view http'), findsNothing);
  expect(find.text('below'), findsOneWidget);
}

Future<void> openAgain(WidgetTester t, String id) async {
  showAdminPreview(t.element(find.text('below')), id);
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

void scene(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
