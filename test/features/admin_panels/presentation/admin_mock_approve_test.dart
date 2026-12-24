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
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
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

class _SlowRepo extends FakeAdminRepository {
  Completer<void>? hold;
  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final h = hold;
    if (h != null) await h.future;
    return super.send(message);
  }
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

  final repo = _SlowRepo();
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

Future<void> openMock(
  WidgetTester t,
  _Host h, {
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

List<Object?> approvals(_Host h) => h.repo.sent
    .map((m) => m['text'])
    .where((t) => t is String && t.startsWith('Approved'))
    .toList();

Future<void> tapApprove(WidgetTester t, _Host h) async {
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

void main() {
  scene('A1a Approve sits directly left of the chat button', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    expect(approve, findsOneWidget);
    expect(chat, findsOneWidget);
    expect(
      find.descendant(
        of: approve,
        matching: find.text(l.adminMockApprove),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    final a = tester.getRect(approve);
    final c = tester.getRect(chat);
    expect(a.right, lessThanOrEqualTo(c.left + 1));
    expect(c.left - a.right, lessThan(24));
    expect((a.center.dy - c.center.dy).abs(), lessThan(8));
    final sem = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Approve this version'), findsOneWidget);
    sem.dispose();
  });

  scene('A1b no conversation: no Approve button', (tester) async {
    final h = _Host();
    await openMock(tester, h, conv: null);
    expect(approve, findsNothing);
    expect(approved, findsNothing);
  });

  scene(
    'A2 tap sends Approved: Mock-M-00012 version 3 to the mock conversation',
    (tester) async {
      final h = _Host();
      await openMock(tester, h, version: 3);
      await tapApprove(tester, h);
      expect(approvals(h), ['Approved: Mock-M-00012 version 3']);
    },
  );

  scene(
    'A3 opened again after its approval: a quiet Approved mark that does nothing',
    (tester) async {
      final h = _Host();
      await openMock(tester, h);
      await tapApprove(tester, h);
      await closed(tester);
      await openAgain(tester, 'f1');
      expect(approve, findsNothing);
      expect(approved, findsOneWidget);
      expect(
        find.descendant(
          of: approved,
          matching: find.text(l.adminMockApproved),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      final sem = tester.ensureSemantics();
      expect(find.bySemanticsLabel('This version is approved'), findsOneWidget);
      sem.dispose();
      await tester.tap(approved, warnIfMissed: false);
      await h.run(
        tester,
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(approvals(h).length, 1);
      expect(
        find.textContaining('view http'),
        findsOneWidget,
        reason: 'the mark closes nothing',
      );
    },
  );

  scene('A4 a newer version brings the Approve button back', (tester) async {
    final h = _Host();
    await openMock(tester, h, version: 1);
    await tapApprove(tester, h);
    await closed(tester);
    await openAgain(tester, 'f1');
    expect(approved, findsOneWidget);
    await add(tester, h, mockItem('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    expect(approve, findsOneWidget);
    expect(approved, findsNothing);
    await tapApprove(tester, h);
    expect(approvals(h).last, 'Approved: Mock-M-00012 version 2');
  });

  scene('A5a Approve closes the viewer by itself, once', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    await tapApprove(tester, h);
    await closed(tester);
    expect(approvals(h).length, 1);
    expect(h.handles.single.closes, 1, reason: 'the mock is shut down');
  });

  scene('A5b the approval survives a save and load of the entry', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    await tapApprove(tester, h);
    final e = h.container
        .read(adminFilesProvider)
        .firstWhere((x) => x.id == 'f1');
    expect(e.approved, isTrue);
    final json = e.toJson();
    expect(json['approved'], true);
    expect(AdminFileEntry.fromJson(json)?.approved, isTrue);
  });

  scene('A6a a failed send keeps Approve and says it was not sent', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h);
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await tapApprove(tester, h);
    expect(approve, findsOneWidget);
    expect(approved, findsNothing);
    expect(
      find.descendant(
        of: notice(),
        matching: find.text(l.adminMockApproveNotSent),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('view http'),
      findsOneWidget,
      reason: 'it stays open',
    );
    h.repo.sendResult = null;
    await tapApprove(tester, h);
    await closed(tester);
  });

  scene('A6b a second tap while sending is ignored', (tester) async {
    final h = _Host();
    await openMock(tester, h);
    h.repo.hold = Completer<void>();
    await tester.tap(approve);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final again = approve.evaluate().isNotEmpty ? approve : approved;
    await tester.tap(again, warnIfMissed: false);
    await tester.pump();
    h.repo.hold!.complete();
    await h.run(
      tester,
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(approvals(h).length, 1);
  });

  scene('A7 a push without a version sends Approved: Mock-M-00012', (
    tester,
  ) async {
    final h = _Host();
    await openMock(tester, h, version: null);
    await tapApprove(tester, h);
    expect(approvals(h), ['Approved: Mock-M-00012']);
    await closed(tester);
  });
}
