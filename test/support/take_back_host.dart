import 'package:flutter_test/flutter_test.dart';

import 'shown_ids.dart' as ids;

import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'mock_list_host.dart';
import 'talk_picker_host.dart' show talkBridge;

final undoBar = k('admin-mock-undo-bar');
final undoButton = k('admin-mock-undo');
final retryButton = k('admin-mock-retry');
final takeBackItem = k('admin-mock-take-back');
Finder menuOf(String id) => k('admin-mock-menu-$id');
Finder shippingOn(String id) => k('admin-mock-shipping-$id');
Finder barSays(String text) =>
    find.descendant(of: undoBar, matching: find.text(text));

/// What the computer lists as approved: [(5, 3)] is mock 5 version 3.
List<Map<String, int>> listed(List<(int, int)> list) => [
  for (final (n, v) in list) {'n': n, 'v': v},
];

/// The Mock tab with a computer that also tells about shipping and taken-back mocks.
class TakeBackHost extends MockListHost {
  TakeBackHost({
    super.store,
    super.root,
    super.drafts,
    super.panels,
    super.brightness,
    super.handle,
    super.more,
  });

  /// Over the real repository the first page keeps loading a while, so it never settles.
  @override
  Future<void> openPanels(WidgetTester t) async {
    if (panels == null) return super.openPanels(t);
    await home(t);
    await t.tap(k('base-open'));
    await go(t, 40);
  }

  /// The computer's dashboard now; a null field is left out, as an older computer does.
  Future<void> dashboard(
    WidgetTester t, {
    Object? approved,
    Object? shipping,
    Object? takenBack,
  }) async => computer(
    t,
    (seq) => [
      AdminItem(
        id: 'dashboard',
        kind: 'dashboard',
        seq: seq,
        removed: false,
        fields: {
          'working': [],
          'sessions': [],
          'bridge_uid': talkBridge,
          'mock_approved': ?approved,
          'mock_shipping': ?shipping,
          'mock_taken_back': ?takenBack,
        },
      ),
    ],
  );

  /// The Mock tab: mock 5 "Tag back" (row f1, [version]) above mock 7 "Other" version 1 (row f2).
  Future<void> start(WidgetTester t, {int? version = 3}) async {
    await openPanels(t);
    await addMocks(t, [mockItem('f2', 7, name: 'Other', version: 1)]);
    now = now.add(const Duration(minutes: 1));
    await addMocks(t, [mockItem('f1', 5, version: version)]);
    await openTab(t, 'Mock');
  }

  Future<void> press(WidgetTester t, Finder f) async {
    if (f == toCheck || f == approvedChip) {
      await t.ensureVisible(f);
      await t.pump();
    }
    await t.tap(f);
    await go(t);
  }

  /// Opens the mock from its row and taps Approve.
  Future<void> approve(WidgetTester t, String id) async {
    await openMock(t, id);
    await tap(t, 'admin-preview-approve');
  }

  /// The Approved list, the three-dot button of the row, Take back approval.
  Future<void> takeBack(WidgetTester t, String id) async {
    await press(t, approvedChip);
    await press(t, menuOf(id));
    await press(t, takeBackItem);
  }

  /// What the Mock tab shows: the rows under To check and under Approved. Leaves the tab on To check.
  Future<void> expectLists(
    WidgetTester t, {
    required List<String> open,
    required List<String> approved,
    String? reason,
  }) async {
    await press(t, approvedChip);
    for (final id in ['f1', 'f2']) {
      expect(
        mockRow(id),
        approved.contains(id) ? findsOneWidget : findsNothing,
        reason: '${reason ?? ''} $id under Approved',
      );
    }
    await press(t, toCheck);
    for (final id in ['f1', 'f2']) {
      expect(
        mockRow(id),
        open.contains(id) ? findsOneWidget : findsNothing,
        reason: '${reason ?? ''} $id under To check',
      );
    }
    expect(
      find.descendant(
        of: toCheck,
        matching: find.text(ids.toCheck(open.length)),
        matchRoot: true,
      ),
      open.isEmpty ? anything : findsOneWidget,
      reason: 'the number on the chip',
    );
  }

  /// The approval and take-back lines sent, in order.
  List<String> get lines => [
    for (final m in repo.sent)
      if ('${m['text']}'.startsWith('Approv')) '${m['text']}',
  ];
}
