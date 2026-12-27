import 'dart:convert';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/mock_list_host.dart';
import '../../../support/spy_admin_draft_store.dart';
import '../../../support/take_back_host.dart';
import '../../../support/talk_picker_host.dart' show talkBridge;

/// The real screen, notifiers and repository; only the server's HTTP and the cipher are fakes.
class RealRepoScene {
  RealRepoScene({
    this.handle,
    this.more = const [],
    this.direct = false,
    RealRepoScene? before,
  }) : rig = before?.rig ?? DoorRig(),
       _row = before?._row ?? 0,
       drafts = SpyAdminDraftStore(before?.drafts.saved),
       _again = before != null;

  /// The phone also has the direct way to the computer ([DoorRig.doorHttp]).
  final bool direct;

  /// [rig], keys and [drafts] go on after a restart of the app ("before").
  final DoorRig rig;
  final SpyAdminDraftStore drafts;
  final bool _again;
  final PreviewHandle Function()? handle;
  final List<Override> more;
  late final TakeBackHost h;
  int _row;

  Future<void> start(WidgetTester t) async {
    // The server client keeps a real timer, so it is made outside the test clock.
    final panels = await t.runAsync(() async {
      if (!_again) await rig.saveKeys(directRail: direct);
      return direct ? rig.repo : rig.cloud;
    });
    h = TakeBackHost(
      panels: panels,
      drafts: drafts,
      handle: handle,
      more: more,
    );
    _put({
      't': 'snapshot',
      'id': 's1',
      'part': 1,
      'parts': 1,
      'cursor': 5,
      'truncated': false,
      'items': [for (final i in h.items) _wire(i)],
    });
    await h.start(t);
  }

  Map<String, Object?> _wire(AdminItem i) => {
    'id': i.id,
    'kind': i.kind,
    'seq': i.seq,
    'removed': i.removed,
    'fields': i.fields,
  };

  /// One sealed message of the computer waits on the server.
  void _put(Map<String, Object?> message) {
    _row++;
    final wire = LinkRustApi.current.seal(
      jsonEncode(message),
      dir: 0,
      seq: _row,
    );
    final hex = wire.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    rig.cloudHttp.rows.add({
      'id': _row,
      'epoch': 7,
      'seq': _row,
      'body': '\\x$hex',
    });
  }

  /// The computer sends its dashboard and the phone reads it.
  Future<void> dashboard(WidgetTester t, Map<String, Object?> mocks) async {
    _put({
      't': 'items',
      'cursor': 5 + _row,
      'items': [
        {
          'id': 'dashboard',
          'kind': 'dashboard',
          'seq': _row + 1,
          'removed': false,
          'fields': {
            'working': [],
            'sessions': [],
            'bridge_uid': talkBridge,
            ...mocks,
          },
        },
      ],
    });
    h.container.read(adminPanelsProvider.notifier).refresh().ignore();
    await h.go(t, 40);
  }

  /// The computer sends [items] and the phone reads them.
  Future<void> computer(WidgetTester t, List<AdminItem> items) async {
    _put({
      't': 'items',
      'cursor': 5 + _row,
      'items': [for (final i in items) _wire(i)],
    });
    h.container.read(adminPanelsProvider.notifier).refresh().ignore();
    await h.go(t, 40);
  }

  /// The approval and take-back lines the phone sealed for the computer.
  List<Object?> get lines => [
    for (final m in LinkRustApi.current.sealed)
      if ('${m['text']}'.startsWith('Approv')) m['text'],
  ];
}

void main() {
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(RustLib.dispose);
  testWidgets(
    'approve, Undo and the computer that names it taken back, over the real repository',
    (WidgetTester t) async {
      final s = RealRepoScene();
      await s.start(t);
      final h = s.h;
      await h.approve(t, 'f1');
      expect(s.lines, ['Approved: Mock-M-00005 version 3']);
      final sends = s.rig.cloudHttp.count('admin_view_send');
      await h.press(t, undoButton);
      expect(s.lines.last, 'Approval taken back: Mock-M-00005 version 3');
      expect(s.rig.cloudHttp.count('admin_view_send'), sends + 1);
      await s.dashboard(t, {
        'mock_approved': listed([(5, 3)]),
      });
      await h.expectLists(
        t,
        open: ['f1', 'f2'],
        approved: [],
        reason: 'a late listing',
      );
      await h.close(t);
    },
  );

  testWidgets('the computer names it taken back, then approves it again', (
    WidgetTester t,
  ) async {
    final s = RealRepoScene();
    await s.start(t);
    final h = s.h;
    await h.approve(t, 'f1');
    await h.press(t, undoButton);
    await s.dashboard(t, {
      'mock_approved': [],
      'mock_taken_back': {'5': 3},
    });
    await s.dashboard(t, {
      'mock_approved': listed([(5, 3)]),
    });
    await h.expectLists(
      t,
      open: ['f2'],
      approved: ['f1'],
      reason: 'approved again',
    );
    await h.close(t);
  });

  testWidgets(
    'the server refuses the take-back: Not sent, still Approved; Try again takes it back',
    (WidgetTester t) async {
      final s = RealRepoScene();
      await s.start(t);
      final h = s.h;
      await s.dashboard(t, {
        'mock_approved': listed([(5, 3)]),
      });
      // A real refusal; a server error (500) waits, see "a busy server".
      s.rig.cloudHttp.refusing['admin_view_send'] = (403, '42501');
      await h.takeBack(t, 'f1');
      expect(barSays('Not sent. The approval still counts.'), findsOneWidget);
      expect(
        mockRow('f1'),
        findsOneWidget,
        reason: 'still in the Approved list',
      );
      s.rig.cloudHttp.refusing.clear();
      await h.press(t, retryButton);
      expect(undoBar, findsOneWidget);
      expect(barSays('Taken back'), findsOneWidget);
      await h.expectLists(
        t,
        open: ['f1', 'f2'],
        approved: [],
        reason: 'taken back',
      );
      await h.close(t);
    },
  );

  testWidgets('shipping from the computer closes the way back', (
    WidgetTester t,
  ) async {
    final s = RealRepoScene();
    await s.start(t);
    final h = s.h;
    await s.dashboard(t, {
      'mock_approved': listed([(5, 3)]),
      'mock_shipping': {'5': 3},
    });
    await h.press(t, approvedChip);
    expect(shippingOn('f1'), findsOneWidget);
    expect(menuOf('f1'), findsNothing);
    await h.close(t);
  });
}
