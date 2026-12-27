import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'talk_picker_host.dart';

/// The real Admin Panels over fakes, with mocks the computer pushed and its approved list.
class _Handle implements PreviewHandle {
  @override
  final Uri entryUri = Uri.parse('http://127.0.0.1:4321/t0/index.html');

  @override
  Future<void> get failed => Completer<void>().future;

  @override
  Future<void> close() async {}
}

AdminItem mockItem(
  String id,
  int n, {
  String name = 'Tag back',
  int? version,
  String conv = 'c1',
}) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(
      path:
          '$talkBridge/${id.hashCode.toUnsigned(32).toRadixString(16).padLeft(32, '0')}',
      name: 'mock.zip',
      mime: 'application/zip',
      conv: conv,
      exp: testNowSeconds + 3 * 86400,
    ).toJson(),
    'view': 'preview',
    'mock': n,
    'mockName': name,
    'version': ?version,
    'kind': 'file',
    'v': 1,
  },
);

class MockListHost extends TalkPickerHost {
  MockListHost({
    super.store,
    super.root,
    super.drafts,
    super.videos,
    super.photoIds,
    super.panels,
    super.brightness,
    PreviewHandle Function()? handle,
    List<Override> more = const [],
  }) : super(
         extra: [
           previewOpenerProvider.overrideWithValue(
             (p) async => handle?.call() ?? _Handle(),
           ),
           previewViewProvider.overrideWithValue((uri) => Text('view $uri')),
           ...more,
         ],
       );

  int _row = 1;

  AdminItem dash(Object? approved) => AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: _row,
    removed: false,
    fields: {
      'working': [],
      'sessions': [],
      'bridge_uid': talkBridge,
      'mock_approved': ?approved,
    },
  );

  void startWith(Object? approved) {
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash(approved), items[1]]),
      ],
    ];
  }

  Future<void> computer(
    WidgetTester t,
    List<AdminItem> Function(int seq) build, {
    List<AdminAnswerResult> results = const [],
  }) async {
    _row++;
    repo.fetchQueue = [
      [
        deltaRow(
          _row,
          _row,
          cursor: 5 + _row,
          items: build(_row),
          results: results,
        ),
      ],
    ];
    await t.runAsync(
      () => container.read(adminPanelsProvider.notifier).refresh(),
    );
    await go(t);
  }

  Future<void> approvedOnComputer(WidgetTester t, Object? approved) =>
      computer(t, (seq) => [dash(approved)]);

  Future<void> addMocks(WidgetTester t, List<AdminItem> mocks) async {
    transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await t.runAsync(() async {
      await container
          .read(adminFilesProvider.notifier)
          .ingest(mocks, bridgeUid: talkBridge);
    });
    await go(t);
  }

  Future<void> openPanels(WidgetTester t) async {
    await home(t);
    await t.tap(find.byKey(const ValueKey('base-open')));
    await t.pumpAndSettle();
  }

  Future<void> openTab(WidgetTester t, String label) async {
    final bar = find.byKey(const ValueKey('admin-bottom-bar'));
    // shortcut: callers still say 'Mock'; the button is called 'Mocks' (Mock-M-00013)
    final item = find.descendant(
      of: bar,
      matching: find.text(label == 'Mock' ? 'Mocks' : label),
    );
    if (label == 'Talk') {
      await t.drag(bar, const Offset(600, 0));
      await t.pump(const Duration(seconds: 1));
    }
    await t.dragUntilVisible(item, bar, const Offset(-150, 0));
    await t.tap(item);
    await go(t);
  }

  Future<void> openMock(WidgetTester t, String id) async {
    await tap(t, 'admin-mock-$id');
  }

  Future<void> openMockChat(WidgetTester t, String id) async {
    await openMock(t, id);
    await tap(t, 'admin-preview-chat');
    expect(
      find.byKey(const ValueKey('admin-talk-input')),
      findsOneWidget,
      reason: 'setup: the chat of the mock is open',
    );
  }

  Future<void> send(WidgetTester t, String text) async {
    await type(t, text);
    await tap(t, 'admin-talk-send');
  }

  List<Map<String, Object?>> get texts => [
    for (final m in repo.sent)
      if (m['kind'] == 'talk') Map<String, Object?>.from(m),
  ];
}

Finder k(String key) => find.byKey(ValueKey(key));

/// A filter button may stand off screen: the row swipes.
Future<void> showChip(WidgetTester t, Finder f) async {
  if (f == toCheck || f == approvedChip) {
    await t.ensureVisible(f);
    await t.pump();
  }
}

Finder mockRow(String id) => k('admin-mock-$id');

final toCheck = k('admin-mock-filter-open');
final approvedChip = k('admin-mock-filter-approved');
final aboutChip = k('admin-talk-about');

Finder redNumber(int n) => find.descendant(
  of: find.descendant(of: k('admin-bar-5'), matching: find.byType(Badge)),
  matching: find.text('$n'),
);

Finder anyRedNumber() =>
    find.descendant(of: k('admin-bar-5'), matching: find.byType(Badge));
