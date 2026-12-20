// ignore_for_file: library_private_types_in_public_api

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_actions.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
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

AdminItem item(
  String id,
  String name,
  String mime, {
  int exp = testNowSeconds + 86400,
}) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(name: name, mime: mime, exp: exp).toJson(),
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

final card = find.byKey(const ValueKey('admin-file-f1'));
final share = find.byKey(const ValueKey('admin-file-menu-share'));
final save = find.byKey(const ValueKey('admin-file-menu-save'));

Future<void> hold(WidgetTester t) async {
  await t.longPress(card);
  await t.pumpAndSettle();
}

Future<void> choose(WidgetTester t, _Host h, Finder f) async {
  await t.tap(f);
  await h.run(t, () => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pumpAndSettle();
}

Future<void> failed(WidgetTester t, _Host h) async {
  h.transfer.receiveResult = const Err(NetworkFailure('x'));
  await h.run(
    t,
    () => h.ctrl.ingest([
      item('f1', 'a.pdf', 'application/pdf'),
    ], bridgeUid: bridge),
  );
  await t.pump();
}

final l = lookupAppLocalizations(const Locale('en'));

Future<void> done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets(
    'F7a hold a ready card shows our menu with Share and Save to Downloads',
    (tester) async {
      final h = _Host();
      await h.pump(tester);
      await ready(tester, h, 'a.pdf', 'application/pdf', '/tmp/in/a.pdf');
      await hold(tester);
      expect(share, findsOneWidget);
      expect(save, findsOneWidget);
      expect(
        find.descendant(
          of: share,
          matching: find.text(l.adminShare),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: save,
          matching: find.text(l.adminTalkFileSaveToDownloads),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(h.devices.opened, isEmpty);
      await done(tester);
    },
  );

  testWidgets('F7b tapping outside closes the menu, nothing happens', (
    tester,
  ) async {
    final h = _Host();
    await h.pump(tester);
    await ready(tester, h, 'a.pdf', 'application/pdf', '/tmp/in/a.pdf');
    await hold(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(share, findsNothing);
    expect(save, findsNothing);
    expect(h.actions.shares, isEmpty);
    expect(h.actions.saves, isEmpty);
    expect(h.devices.opened, isEmpty);
    await done(tester);
  });

  testWidgets('F7c Back closes the menu, nothing happens', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await ready(tester, h, 'a.pdf', 'application/pdf', '/tmp/in/a.pdf');
    await hold(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(share, findsNothing);
    expect(save, findsNothing);
    expect(card, findsOneWidget);
    await done(tester);
  });

  testWidgets('F7d hold a failed card shows the same menu', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await failed(tester, h);
    await hold(tester);
    expect(share, findsOneWidget);
    expect(save, findsOneWidget);
    expect(h.transfer.receives.length, 1);
    await done(tester);
  });

  testWidgets('F8 Share hands the file to the share screen', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await ready(tester, h, 'a.pdf', 'application/pdf', '/tmp/in/a.pdf');
    await hold(tester);
    await choose(tester, h, share);
    expect(h.actions.shares, ['/tmp/in/a.pdf']);
    expect(h.actions.saves, isEmpty);
    expect(share, findsNothing);
    await done(tester);
  });

  testWidgets('F9 Save to Downloads saves and says so', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await ready(tester, h, 'a.pdf', 'application/pdf', '/tmp/in/a.pdf');
    await hold(tester);
    await choose(tester, h, save);
    expect(h.actions.saves.length, 1);
    expect(h.actions.saves.single.path, '/tmp/in/a.pdf');
    expect(h.actions.saves.single.name, 'a.pdf');
    expect(find.text(l.adminTalkFileSaved), findsOneWidget);
    expect(find.text(l.adminTalkFileSaveFailed), findsNothing);
    expect(h.actions.shares, isEmpty);
    await done(tester);
  });

  testWidgets('F10 a failed save says so', (tester) async {
    final h = _Host();
    h.actions.saveOk = false;
    await h.pump(tester);
    await ready(tester, h, 'a.pdf', 'application/pdf', '/tmp/in/a.pdf');
    await hold(tester);
    await choose(tester, h, save);
    expect(find.text(l.adminTalkFileSaveFailed), findsOneWidget);
    expect(find.text(l.adminTalkFileSaved), findsNothing);
    await done(tester);
  });

  testWidgets(
    'F11a Share on a not downloaded card downloads first with progress',
    (tester) async {
      final h = _Host();
      await h.pump(tester);
      await failed(tester, h);
      h.transfer.receiveHold = Completer<Result<String>>();
      await hold(tester);
      await tester.tap(share);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.transfer.receives.length, 2);
      expect(find.text(l.adminTalkFileDownloading), findsOneWidget);
      expect(h.actions.shares, isEmpty);
      h.transfer.receiveHold!.complete(const Ok('/tmp/in/new.pdf'));
      for (var i = 0; i < 5; i++) {
        await h.run(
          tester,
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(h.actions.shares, ['/tmp/in/new.pdf']);
      await done(tester);
    },
  );

  testWidgets(
    'F11b Save on a not downloaded card downloads first, then saves',
    (tester) async {
      final h = _Host();
      await h.pump(tester);
      await failed(tester, h);
      h.transfer.receiveHold = Completer<Result<String>>();
      await hold(tester);
      await tester.tap(save);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 300));
      expect(h.transfer.receives.length, 2);
      expect(find.text(l.adminTalkFileDownloading), findsOneWidget);
      h.transfer.receiveHold!.complete(const Ok('/tmp/in/new.pdf'));
      for (var i = 0; i < 5; i++) {
        await h.run(
          tester,
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(h.actions.saves.single.path, '/tmp/in/new.pdf');
      expect(find.text(l.adminTalkFileSaved), findsOneWidget);
      await done(tester);
    },
  );

  testWidgets('F12a the download fails: failure line shown, nothing shared', (
    tester,
  ) async {
    final h = _Host();
    await h.pump(tester);
    await failed(tester, h);
    await hold(tester);
    await tester.tap(share);
    for (var i = 0; i < 5; i++) {
      await h.run(
        tester,
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(h.transfer.receives.length, 2);
    expect(find.text(l.adminTalkFileDownloadFailed), findsOneWidget);
    expect(h.actions.shares, isEmpty);
    expect(h.actions.saves, isEmpty);
    await done(tester);
  });

  testWidgets('F12b same with save', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await failed(tester, h);
    await hold(tester);
    await tester.tap(save);
    for (var i = 0; i < 5; i++) {
      await h.run(
        tester,
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(h.transfer.receives.length, 2);
    expect(find.text(l.adminTalkFileDownloadFailed), findsOneWidget);
    expect(h.actions.saves, isEmpty);
    expect(find.text(l.adminTalkFileSaved), findsNothing);
    await done(tester);
  });

  testWidgets('F13a hold a sent card shows no menu', (tester) async {
    final h = _Host();
    await h.pump(tester);
    h.transfer.uploadResult = Ok(testPointer(dir: AdminFileDir.up));
    await h.run(
      tester,
      () => h.ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      ),
    );
    await tester.pump();
    await tester.longPress(find.byType(AdminFileRow));
    await tester.pumpAndSettle();
    expect(share, findsNothing);
    expect(save, findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    await done(tester);
  });

  testWidgets('F13b hold an expired card shows no menu', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await h.run(
      tester,
      () => h.ctrl.ingest([
        item('f1', 'a.pdf', 'application/pdf', exp: testNowSeconds - 10),
      ], bridgeUid: bridge),
    );
    await tester.pump();
    await hold(tester);
    expect(share, findsNothing);
    expect(save, findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(h.transfer.receives, isEmpty);
    await done(tester);
  });

  testWidgets('F13c hold an update-needed card shows no menu', (tester) async {
    final h = _Host();
    await h.pump(tester);
    await h.run(
      tester,
      () => h.ctrl.ingest([item('f1', 'a.pdf', 'application/pdf')]),
    );
    await tester.pump();
    await hold(tester);
    expect(share, findsNothing);
    expect(save, findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    await done(tester);
  });
}
