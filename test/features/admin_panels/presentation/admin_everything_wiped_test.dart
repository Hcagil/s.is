// All local data is deleted when the phone is not the owner's any more, when
// the link is new, and when it is gone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_entry_provider.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import 'package:sis/features/auth/application/session_controller.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/talk_picker_host.dart' show TalkSession;
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  late MemoryAdminFileStore files;
  late FakeAdminFileTransfer transfer;

  AdminItem written() => rig.q(
    'Q-3',
    topic: 'chat',
    sub: 's3',
    at: 1,
    kind: 'text',
    answers: const [],
  );
  List<AdminItem> items() => [
    rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
    written(),
  ];

  AdminFileEntry photo() => AdminFileEntry(
    id: 'f1',
    dir: AdminFileDir.down,
    name: 'a.jpg',
    size: 100,
    state: AdminFileState.ready,
    at: testNowSeconds,
    localPath: '/tmp/in/a.jpg',
    pointer: testPointer(),
  );

  /// Panels opened once, with something stored in each of the four places.
  Future<void> filled(WidgetTester t) async {
    rig.entry = true;
    rig.realEntry = false;
    rig.extra = const [];
    files = MemoryAdminFileStore();
    transfer = FakeAdminFileTransfer();
    await files.save([photo()]);
    rig.useClock();
    rig.now = DateTime.fromMillisecondsSinceEpoch(
      testNowSeconds * 1000,
      isUtc: true,
    );
    rig.extra = [
      ...rig.extra,
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(files),
    ];
    // A Talk draft belongs to no question, so no new list can drop it.
    rig.spy.saved = {'talk:c-1': 'half typed'};
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    await rig.pick(t, 'b');
    await rig.tapBack(t);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(
      rig.spy.saved.toString(),
      contains('Q-1'),
      reason: 'setup: a draft is stored',
    );
    expect(rig.spy.saved, contains('talk:c-1'), reason: 'setup: Talk draft');
    expect(rig.snaps.saved, isNotNull, reason: 'setup: a snapshot is stored');
    expect(
      (await rig.seen.load()).toString(),
      contains('Q-1'),
      reason: 'setup: seen marks are stored',
    );
    expect(await files.load(), isNotEmpty, reason: 'setup: a file is listed');
  }

  /// Leaves the panels; home stays.
  Future<void> closePanels(WidgetTester t) async {
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.popUntil((r) => r.isFirst);
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('admin-bottom-bar')),
      findsNothing,
      reason: 'setup: the panels are closed',
    );
  }

  /// The status changes; for a new link the computer also sends a new list.
  void change(Result<AdminStatus?> status) {
    rig.repo.statusResult = status;
    if (status case Ok(value: AdminStatus(epoch: 2))) {
      final item = rig.q('Q-9', topic: 'chat', sub: 's9', at: 9);
      rig.repo.fetchQueue = [
        [
          snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: [item]),
        ],
      ];
    }
  }

  Future<void> allGone(WidgetTester t) async {
    await t.pump(const Duration(seconds: 1));
    expect(rig.spy.saved, isEmpty, reason: 'drafts');
    final list = rig.snaps.saved?.snapshot.toJson().toString() ?? '';
    expect(list, isNot(contains('Q-1')), reason: 'snapshot');
    expect(
      (await rig.seen.load()).toString(),
      isNot(contains('Q-1')),
      reason: 'seen marks',
    );
    expect(await files.load(), isEmpty, reason: 'file list');
    expect(transfer.wipes, greaterThan(0), reason: 'files on the phone');
  }

  final cases = <String, Result<AdminStatus?>>{
    'not the owner any more': const Ok<AdminStatus?>(null),
    'a new link': const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 2)),
    'unlinked': const Ok(AdminStatus(AdminLinkPhase.unlinked, epoch: 0)),
  };
  for (final name in cases.keys) {
    rig.scene('$name, seen with the panels open: everything is deleted', (
      tester,
    ) async {
      await filled(tester);
      change(cases[name]!);
      await rig.container.read(adminPanelsProvider.notifier).refresh();
      await rig.advance(tester, const Duration(seconds: 6));
      await allGone(tester);
    });
    rig.scene(
      '$name, seen at home with the panels closed: everything is deleted',
      (tester) async {
        await filled(tester);
        await closePanels(tester);
        change(cases[name]!);
        for (var i = 0; i < 4; i++) {
          await rig.advance(tester, const Duration(seconds: 6));
        }
        await allGone(tester);
      },
    );
    rig.scene('$name, seen at the next start: everything is deleted', (
      tester,
    ) async {
      await filled(tester);
      change(cases[name]!);
      await rig.restart(tester, size: size, killed: true, locked: true);
      await rig.advance(tester, const Duration(seconds: 6));
      await allGone(tester);
    });
  }
  for (final name in cases.keys) {
    rig.scene('$name, seen at the next start at home: everything is deleted', (
      tester,
    ) async {
      await filled(tester);
      change(cases[name]!);
      await rig.restart(tester, size: size, killed: true, atHome: true);
      for (var i = 0; i < 4; i++) {
        await rig.advance(tester, const Duration(seconds: 6));
      }
      expect(rig.unlock.calls, 1, reason: 'setup: the panels stayed closed');
      await allGone(tester);
    });
  }

  /// The next start at home, where the app itself asks the server who the owner is.
  Future<void> startAtHome(WidgetTester t, Result<AdminStatus?> answer) async {
    await filled(t);
    change(answer);
    rig.realEntry = true;
    rig.extra = [
      ...rig.extra,
      sessionControllerProvider.overrideWith(TalkSession.new),
    ];
    final asked = rig.repo.statusCalls;
    await rig.restart(t, size: size, killed: true, atHome: true);
    for (var i = 0; i < 4; i++) {
      await rig.advance(t, const Duration(seconds: 6));
    }
    expect(
      rig.repo.statusCalls,
      greaterThan(asked),
      reason: 'setup: the server was asked at this start',
    );
    expect(rig.unlock.calls, 1, reason: 'setup: the panels stayed closed');
    expect(
      await rig.container.read(adminEntryProvider.future),
      isFalse,
      reason: 'setup: the real check of the app ran and did not say owner',
    );
  }

  rig.scene(
    'N3: ownership taken away while the app was closed: everything is deleted',
    (tester) async {
      await startAtHome(tester, cases['not the owner any more']!);
      await allGone(tester);
    },
  );

  final faults = <String, Result<AdminStatus?>>{
    'no network': const Err(NetworkFailure('no route')),
    'a timeout': const Err(NetworkFailure('timeout')),
    'the rate limit': const Err(NetworkFailure('Too many tries')),
  };
  for (final name in faults.keys) {
    rig.scene('$name at the next start: nothing is deleted', (tester) async {
      await startAtHome(tester, faults[name]!);
      expect(rig.spy.saved.toString(), contains('Q-1'), reason: 'drafts');
      expect(rig.spy.saved, contains('talk:c-1'), reason: 'Talk draft');
      expect(
        rig.snaps.saved?.snapshot.toJson().toString() ?? '',
        contains('Q-1'),
        reason: 'snapshot',
      );
      expect(
        (await rig.seen.load()).toString(),
        contains('Q-1'),
        reason: 'seen marks',
      );
      expect(await files.load(), isNotEmpty, reason: 'file list');
      expect(transfer.wipes, 0, reason: 'files on the phone');
    });
  }

  rig.scene('still linked: everything stays', (tester) async {
    await filled(tester);
    await closePanels(tester);
    for (var i = 0; i < 4; i++) {
      await rig.advance(tester, const Duration(seconds: 6));
    }
    expect(rig.spy.saved.toString(), contains('Q-1'), reason: 'drafts');
    expect(rig.snaps.saved, isNotNull, reason: 'snapshot');
    expect(
      (await rig.seen.load()).toString(),
      contains('Q-1'),
      reason: 'seen marks',
    );
    expect(await files.load(), isNotEmpty, reason: 'file list');
    expect(transfer.wipes, 0, reason: 'files on the phone');
  });
}
