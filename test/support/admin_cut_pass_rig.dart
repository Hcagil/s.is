// test/support/admin_cut_pass_rig.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../features/admin_panels/application/admin_background_pass_open_test.dart'
    show HeldSnapStore, dashboardItem, fileItem;
import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'talk_picker_host.dart' show TalkSession;

/// The whole list as the computer sends it: two questions and one file.
AdminRow fullRow(int id) => snapRow(
  id,
  id,
  snapId: 's$id',
  cursor: 10 + id,
  items: [dashboardItem, qItem('Q-1'), qItem('Q-2')],
  files: [fileItem('f1')],
);

/// Like the real server: every row after the id asked for comes each time, and a resync is answered with the whole list.
class RowServer extends FakeAdminRepository {
  final List<AdminRow> rows = [];
  Completer<void>? numberHold;
  int numberWaiting = 0;

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    fetchCalls.add(afterId);
    return Ok([
      for (final r in rows)
        if (r.id > afterId) r,
    ]);
  }

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    if (message['kind'] == 'resync') {
      rows.add(fullRow(rows.length + 1));
    }
    return super.send(message);
  }

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async {
    final h = numberHold;
    if (h != null) {
      numberWaiting++;
      await h.future;
    }
    await super.saveLastDownSeq(epoch, seq);
  }
}

/// Like the real store on the phone: reads, saves and clears run one after the other, so a clear waits for a save that is still running.
class OrderedSnapStore extends HeldSnapStore {
  Future<void> _last = Future<void>.value();

  @override
  Future<AdminSavedSnapshot?> load() async {
    await _last;
    return super.load();
  }

  @override
  Future<void> save(AdminSavedSnapshot saved) =>
      _last = _last.then((_) => super.save(saved));

  @override
  Future<void> clear() => _last = _last.then((_) => super.clear());
}

const savePoints = [
  'the save of the number',
  'the save of the snapshot',
  'the download of the file',
];

class CutPass {
  final repo = RowServer();
  final unlock = FakeAdminUnlock();
  final snap = OrderedSnapStore();
  final transfer = FakeAdminFileTransfer()
    ..receiveResult = const Ok('/tmp/in/x.bin');
  final files = MemoryAdminFileStore();
  late final ProviderContainer c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(TalkSession.new),
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(unlock),
      adminSnapshotStoreProvider.overrideWithValue(snap),
      adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(files),
      adminClockProvider.overrideWithValue(
        () => DateTime.fromMillisecondsSinceEpoch(
          testNowSeconds * 1000,
          isUtc: true,
        ),
      ),
    ],
  );
  AdminPanelsController get ctrl => c.read(adminPanelsProvider.notifier);
  AdminPanelsState get state => c.read(adminPanelsProvider);
  List<String> get fileIds => [
    for (final e in c.read(adminFilesProvider)) e.id,
  ];

  /// The panels were opened once and hold one question; the new row waits at the server.
  static Future<CutPass> start({required bool delta}) async {
    final w = CutPass();
    w.c.listen(adminOwnerWipeProvider, (_, _) {});
    w.c.listen(adminPanelsProvider, (_, _) {});
    w.c.listen(adminFilesProvider, (_, _) {});
    await w.c.read(sessionControllerProvider.future);
    await pumpEventQueue();
    w.repo.rows.add(snapRow(1, 1, items: [dashboardItem, qItem('Q-1')]));
    await w.open();
    expect(w.state.hasSnapshot, isTrue, reason: 'setup');
    expect(w.state.snapshot.questions, hasLength(1), reason: 'setup');
    w.repo.rows.add(
      delta
          ? deltaRow(
              2,
              2,
              cursor: 6,
              items: [qItem('Q-2')],
              files: [fileItem('f1')],
            )
          : fullRow(2),
    );
    return w;
  }

  Future<void> open() async {
    ctrl.setForeground(true);
    await ctrl.open('r').timeout(const Duration(seconds: 5));
    await ctrl.refresh().timeout(const Duration(seconds: 5));
    await pumpEventQueue();
  }

  void lockNow() {
    ctrl.setForeground(false);
    expect(ctrl.lock(), isTrue, reason: 'setup: a real lock');
  }

  /// The next pass waits at [where] until the returned function is called.
  void Function() holdAt(String where) {
    final gate = Completer<void>();
    switch (where) {
      case 'the save of the number':
        repo.numberHold = gate;
        break;
      case 'the save of the snapshot':
        snap.hold = gate;
        break;
      default:
        transfer.receiveHold = Completer<Result<String>>();
        break;
    }
    return () {
      final r = transfer.receiveHold;
      repo.numberHold = null;
      snap.hold = null;
      transfer.receiveHold = null;
      gate.complete();
      r?.complete(const Ok('/tmp/in/x.bin'));
    };
  }

  void expectHeld(String where) {
    var n = transfer.receives.length;
    if (where == 'the save of the number') n = repo.numberWaiting;
    if (where == 'the save of the snapshot') n = snap.waiting;
    expect(n, greaterThan(0), reason: 'setup: the pass waits at $where');
  }

  void signOut() => (c.read(sessionControllerProvider.notifier) as TalkSession)
      .emit(const SignedOut());
}
