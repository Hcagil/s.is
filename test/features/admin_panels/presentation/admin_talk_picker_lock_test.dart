import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_entry_provider.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/presentation/admin_entry_button.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../../../support/file_fakes.dart';
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import '../../../support/spy_admin_draft_store.dart';

import 'package:sis/features/admin_panels/application/admin_drafts.dart';

// Fake picker that can be held
class HeldPicker extends DeviceFilesFake {
  Completer<FilePick>? held;
  @override
  Future<FilePick> pick() {
    picks++;
    held = Completer<FilePick>();
    return held!.future;
  }
}

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
  void emit(SessionState s) => state = AsyncData(s);
}

const bridge = '11111111-2222-4333-8444-555555555555';

void main() {
  late ProviderContainer container;
  late FakeAdminRepository repo;
  late FakeAdminUnlock unlock;
  late FakeAdminFileTransfer transfer;
  late HeldPicker devices;
  late DateTime now;
  late MemoryAdminFileStore store;
  late FakeAdminSnapshotStore snap;
  late SpyAdminDraftStore drafts;
  final file = picked('n1');
  final AdminItem dash = AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
  );
  final AdminItem conv = AdminItem(
    id: 'c:c1',
    kind: 'talk',
    seq: 1,
    removed: false,
    fields: {
      'id': 'c1',
      'topic': 'Topic',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
    },
  );

  setUp(() async {
    repo = FakeAdminRepository();
    unlock = FakeAdminUnlock();
    transfer = FakeAdminFileTransfer();
    devices = HeldPicker();
    now = DateTime.fromMillisecondsSinceEpoch(
      testNowSeconds * 1000,
      isUtc: true,
    );
    store = MemoryAdminFileStore();
    snap = FakeAdminSnapshotStore();
    drafts = SpyAdminDraftStore();
    container = ProviderContainer(
      overrides: [
        adminEntryProvider.overrideWith((ref) async => true),
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(snap),
        adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
        adminClockProvider.overrideWithValue(() => now),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(store),
        deviceFilesProvider.overrideWithValue(devices),
        sessionControllerProvider.overrideWith(_Session.new),
        adminDraftStoreProvider.overrideWithValue(drafts),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
    container.listen(adminOwnerWipeProvider, (_, _) {});
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash, conv]),
      ],
    ];
    await container.read(sessionControllerProvider.future);
  });

  // Helpers
  Future<void> pumpApp(
    WidgetTester tester,
    ProviderContainer container, {
    bool withEntry = true,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) => Scaffold(
              appBar: AppBar(
                actions: withEntry ? const [AdminEntryButton()] : const [],
              ),
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('base-open'),
                  onPressed: () => showAdminPanels(ctx),
                  child: const Text('Base'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('base-open')));
    await tester.pumpAndSettle();
  }

  Future<void> openTalk(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openConv(WidgetTester tester, {bool withEntry = true}) async {
    await pumpApp(tester, container, withEntry: withEntry);
    await openTalk(tester);
    await tester.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await tester.pumpAndSettle();
    expect(container.read(adminPanelsProvider).hasSnapshot, isTrue);
    expect(find.byKey(const ValueKey('admin-talk-input')), findsOneWidget);
  }

  Future<void> advance(WidgetTester tester, Duration d) async {
    now = now.add(d);
    await tester.pump(d);
  }

  Future<void> startPicker(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('admin-talk-attach')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(devices.picks, 0, reason: 'the card alone opens no picker');
    await tester.tap(find.byKey(const ValueKey('attach-file')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(devices.picks, 1);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  // New helpers for realistic lifecycle transitions
  void toBackground(WidgetTester tester) {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void toForeground(WidgetTester tester) {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  bool unlocked() => container.read(adminPanelsProvider).hasSnapshot;

  // Scene helpers
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      addTearDown(() {
        if (tester.binding.lifecycleState == AppLifecycleState.paused) {
          toForeground(tester);
        }
      });
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
      container.dispose();
    });
  }

  // Helper to emit session state
  void emit(SessionState s) =>
      (container.read(sessionControllerProvider.notifier) as _Session).emit(s);

  // Tests
  scene('picker round trip keeps panels open and sends the picked file once', (
    tester,
  ) async {
    await openConv(tester);
    await startPicker(tester);
    toBackground(tester);
    await tester.pump(const Duration(milliseconds: 100));
    toForeground(tester);
    await tester.pump(const Duration(milliseconds: 100));
    devices.held!.complete(FilePick(files: [file]));
    await settle(tester);
    expect(transfer.uploads.length, 1);
    expect(transfer.uploads.single.srcPath, file.path);
    expect(transfer.uploads.single.name, file.name);
    expect(transfer.uploads.single.conv, 'c1');
    expect(unlocked(), isTrue);
    expect(unlock.calls, 1);
    expect(find.byKey(const ValueKey('admin-talk-input')), findsOneWidget);
  });

  scene('pause without a picker locks at once', (tester) async {
    await openConv(tester);
    toBackground(tester);
    await tester.pump();
    expect(unlocked(), isFalse);
    expect(transfer.uploads, isEmpty);
  });

  scene('picker hold ends after 2 minutes and the panels lock', (tester) async {
    await openConv(tester);
    await startPicker(tester);
    toBackground(tester);
    await advance(tester, const Duration(minutes: 1, seconds: 50));
    expect(unlocked(), isTrue);
    await advance(tester, const Duration(seconds: 15));
    expect(unlocked(), isFalse);
    devices.held!.complete(const FilePick());
    await settle(tester);
  });

  scene('cancelled picker sends nothing and a later pause locks', (
    tester,
  ) async {
    await openConv(tester);
    await startPicker(tester);
    toBackground(tester);
    await tester.pump(const Duration(milliseconds: 100));
    toForeground(tester);
    await tester.pump(const Duration(milliseconds: 100));
    devices.held!.complete(const FilePick());
    await settle(tester);
    expect(transfer.uploads, isEmpty);
    expect(unlocked(), isTrue);
    expect(unlock.calls, 1);
    toBackground(tester);
    await tester.pump();
    expect(unlocked(), isFalse);
  });

  scene('picker returns while the app stays hidden and the panels lock', (
    tester,
  ) async {
    await openConv(tester);
    await startPicker(tester);
    toBackground(tester);
    await tester.pump(const Duration(milliseconds: 100));
    devices.held!.complete(FilePick(files: [file]));
    await settle(tester);
    expect(unlocked(), isFalse);
  });

  // New tests
  scene('picker that throws ends the hold so a later pause locks at once', (
    tester,
  ) async {
    await openConv(tester);
    await startPicker(tester); // no runZonedGuarded any more
    devices.held!.completeError(StateError('boom'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(unlocked(), isTrue); // panels still open right after the failed pick
    expect(find.byType(SnackBar), findsNothing); // no notice
    expect(transfer.uploads, isEmpty);
    toBackground(tester);
    await tester.pump();
    expect(unlocked(), isFalse); // hold was cleared: a pause locks at once
    expect(transfer.uploads, isEmpty);
  });

  scene('late lock after the 2 minute hold asks to unlock again on resume', (
    tester,
  ) async {
    await openConv(tester);
    await startPicker(tester);
    toBackground(tester);
    await advance(tester, const Duration(minutes: 2, seconds: 5));
    expect(unlocked(), isFalse);
    expect(unlock.calls, 1);
    toForeground(tester);
    await settle(tester);
    expect(unlock.calls, 2);
    devices.held!.complete(const FilePick());
    await settle(tester);
  });

  scene(
    'resume then pause again while the picker is open gives 2 minutes per pause',
    (tester) async {
      await openConv(tester);
      await startPicker(tester);
      toBackground(tester);
      await advance(tester, const Duration(minutes: 1, seconds: 30));
      toForeground(tester);
      await advance(tester, const Duration(seconds: 10));
      toBackground(tester);
      await advance(tester, const Duration(minutes: 1, seconds: 50));
      expect(unlocked(), isTrue);
      await advance(tester, const Duration(seconds: 15));
      expect(unlocked(), isFalse);
      devices.held!.complete(const FilePick());
      await settle(tester);
    },
  );

  scene(
    'screen alone (no entry button) asks to unlock again after the late lock',
    (tester) async {
      await openConv(tester, withEntry: false);
      await startPicker(tester);
      toBackground(tester);
      await advance(tester, const Duration(minutes: 2, seconds: 5));
      expect(unlocked(), isFalse);
      expect(unlock.calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(unlock.calls, 2);
      devices.held!.complete(const FilePick());
      await settle(tester);
    },
  );

  scene('file picked after the late lock is still sent once', (tester) async {
    await openConv(tester);
    await startPicker(tester);
    toBackground(tester);
    await advance(tester, const Duration(minutes: 2, seconds: 5));
    expect(unlocked(), isFalse);
    devices.held!.complete(FilePick(files: [file]));
    await settle(tester);
    expect(transfer.uploads.length, 1);
    expect(transfer.uploads.single.srcPath, file.path);
    expect(transfer.uploads.single.conv, 'c1');
  });

  // Additional scenes for owner wipe during picker hold
  for (final pair in [
    ('SignedOut', const SignedOut()),
    ('Denied', const Denied()),
    ('Replaced', const Replaced()),
  ]) {
    final label = pair.$1;
    final state = pair.$2;
    scene(
      'owner wipe ($label) during the picker hold locks at once and stays locked after the picker returns',
      (tester) async {
        await openConv(tester);
        await startPicker(tester);
        expect(unlocked(), isTrue);
        emit(state);
        await settle(tester);
        expect(unlocked(), isFalse);
        expect(repo.forgetCalls, 1);
        final polls = repo.fetchCalls.length;
        await advance(tester, const Duration(seconds: 30));
        expect(repo.fetchCalls.length, polls); // poll stopped
        devices.held!.complete(FilePick(files: [file]));
        await settle(tester);
        expect(unlocked(), isFalse); // no auto-unlock
        expect(
          transfer.uploads,
          isEmpty,
          reason: 'a file picked after the wipe must not be uploaded',
        );
        expect(
          container.read(adminFilesProvider),
          isEmpty,
          reason: 'no entry may be created after the wipe',
        );
        expect(
          await store.load(),
          isEmpty,
          reason: 'nothing may be persisted after the wipe',
        );
        expect(unlock.calls, 1); // never asked to unlock again
        await advance(tester, const Duration(seconds: 30));
        expect(unlocked(), isFalse);
      },
    );
  }

  // Dispose while picker hold is on
  testWidgets(
    'dispose while the picker hold is on: a later picker completion raises no error and does not lock',
    (tester) async {
      await openConv(tester);
      await startPicker(tester);
      addTearDown(() => toForeground(tester));
      toBackground(
        tester,
      ); // paused during the hold, so a late completion would want to lock
      // only the controller is disposed (provider invalidated); container and screen stay alive
      container.invalidate(adminPanelsProvider);
      await tester.pump(const Duration(milliseconds: 50));
      final before = [
        unlock.calls,
        snap.saveCalls,
        snap.clearCalls,
        snap.loadCalls,
        repo.statusCalls,
        repo.fetchCalls.length,
        repo.forgetCalls,
        transfer.uploads.length,
        drafts.loads,
        drafts.saves,
        drafts.clears,
      ];
      devices.held!.complete(const FilePick());
      now = now.add(const Duration(minutes: 3));
      await tester.pump(const Duration(minutes: 3));
      expect(tester.takeException(), isNull);
      expect(
        [
          unlock.calls,
          snap.saveCalls,
          snap.clearCalls,
          snap.loadCalls,
          repo.statusCalls,
          repo.fetchCalls.length,
          repo.forgetCalls,
          transfer.uploads.length,
          drafts.loads,
          drafts.saves,
          drafts.clears,
        ],
        before,
        reason:
            'a disposed controller must not lock, write state, fetch or upload',
      );
    },
  );

  testWidgets(
    'dispose while the picker hold is on: picker completes with an error after dispose',
    (tester) async {
      await openConv(tester);
      await startPicker(tester);
      addTearDown(() => toForeground(tester));
      toBackground(
        tester,
      ); // paused during the hold, so a late completion would want to lock
      // only the controller is disposed (provider invalidated); container and screen stay alive
      container.invalidate(adminPanelsProvider);
      await tester.pump(const Duration(milliseconds: 50));
      final before = [
        unlock.calls,
        snap.saveCalls,
        snap.clearCalls,
        snap.loadCalls,
        repo.statusCalls,
        repo.fetchCalls.length,
        repo.forgetCalls,
        transfer.uploads.length,
        drafts.loads,
        drafts.saves,
        drafts.clears,
      ];
      devices.held!.completeError(StateError('boom'));
      now = now.add(const Duration(minutes: 3));
      await tester.pump(const Duration(minutes: 3));
      expect(tester.takeException(), isNull);
      expect(
        [
          unlock.calls,
          snap.saveCalls,
          snap.clearCalls,
          snap.loadCalls,
          repo.statusCalls,
          repo.fetchCalls.length,
          repo.forgetCalls,
          transfer.uploads.length,
          drafts.loads,
          drafts.saves,
          drafts.clears,
        ],
        before,
        reason:
            'a disposed controller must not lock, write state, fetch or upload',
      );
    },
  );
}
