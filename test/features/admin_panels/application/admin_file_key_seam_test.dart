import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import './admin_fakes.dart';
import './admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';
const k = 'RklMRUtFWS1TRUNSRVQtMDEyMzQ1Njc4OWFiY2RlZiE=';

AdminItem fileItemK(String id) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(key: k).toJson(),
    'kind': 'file',
    'v': 1,
  },
);

final dashboardItem = AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
);

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));

class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  void emit(SessionState s) => state = AsyncData(s);
}

class _ThrowingForgetRepo extends FakeAdminRepository {
  @override
  Future<void> forget() async {
    forgetCalls++;
    throw StateError('boom');
  }
}

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late AdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;
  late FakeAdminSnapshotStore snap;
  late FakeAdminSeenStore seen;

  void start([AdminFileStore? s]) {
    store = s ?? store;
    _Session.initial = const Allowed(Member(userId: 'u1', displayName: 'Maya'));
    c = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(_Session.new),
        adminSeenStoreProvider.overrideWithValue(seen),
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(snap),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    c.listen(adminFilesProvider, (_, _) {});
    c.listen(adminOwnerWipeProvider, (_, _) {});
    ctrl = c.read(adminFilesProvider.notifier);
  }

  Future<void> seed() async {
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dashboardItem, fileItemK('f1')]),
      ],
    ];
    transfer.receiveResult = const Ok('/tmp/in/x.bin');
    start();
    await c.read(sessionControllerProvider.future);
    await c.read(adminPanelsProvider.notifier).open('r');
    await c.read(adminPanelsProvider.notifier).refresh();
    await ctrl.ingest([fileItemK('f1')], bridgeUid: bridge);
    await settle();
  }

  setUp(() {
    repo = FakeAdminRepository();
    transfer = FakeAdminFileTransfer();
    store = MemoryAdminFileStore();
    snap = FakeAdminSnapshotStore();
    seen = FakeAdminSeenStore();
  });

  test('control: a pending file entry holds the key', () async {
    start();
    await c.read(sessionControllerProvider.future);
    transfer.receiveHold = Completer<Result<String>>();
    unawaited(ctrl.ingest([fileItemK('f1')], bridgeUid: bridge));
    await settle();
    expect(c.read(adminFilesProvider).single.pointer!.key, k);
    transfer.receiveHold!.complete(const Ok('/tmp/in/x.bin'));
    await settle();
  });

  test('the key never reaches panels answers', () async {
    await seed();
    expect(c.read(adminPanelsProvider).answers.toString(), isNot(contains(k)));
  });

  test('the key never reaches the stored snapshot', () async {
    await seed();
    expect(snap.saved, isNotNull);
    final json = jsonEncode(snap.saved!.snapshot.toJson());
    expect(json, isNot(contains(k)));
  });

  test('the key never reaches logs', () async {
    final logs = <String>[];
    final oldPrint = debugPrint;
    addTearDown(() => debugPrint = oldPrint);
    debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
    await runZoned(
      () async {
        await seed();
        transfer.receiveResult = const Err(NetworkFailure('x'));
        await ctrl.ingest([fileItemK('f2')], bridgeUid: bridge);
        await ctrl.wipe();
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => logs.add(line),
      ),
    );
    expect(logs.join('\n'), isNot(contains(k)));
  });

  test('sign-out seam', () async {
    await seed();
    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await pumpEventQueue();
    await settle();
    expect(c.read(adminFilesProvider), isEmpty);
    expect(await store.load(), isEmpty);
    expect(transfer.wipes, greaterThanOrEqualTo(1));
    expect(transfer.deletedFiles, contains('/tmp/in/x.bin'));
    expect(snap.clearCalls, greaterThanOrEqualTo(1));
    expect(c.read(adminPanelsProvider).answers.isEmpty, true);
  });

  test('sign-out seam with throwing forget', () async {
    final throwingRepo = _ThrowingForgetRepo();
    repo = throwingRepo;
    await seed();
    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await pumpEventQueue();
    await settle();
    expect(c.read(adminFilesProvider), isEmpty);
    expect(await store.load(), isEmpty);
    expect(transfer.wipes, greaterThanOrEqualTo(1));
    expect(transfer.deletedFiles, contains('/tmp/in/x.bin'));
    expect(throwingRepo.forgetCalls, 1);
    expect(snap.clearCalls, greaterThanOrEqualTo(1));
    expect(c.read(adminPanelsProvider).answers.isEmpty, true);
  });
}
