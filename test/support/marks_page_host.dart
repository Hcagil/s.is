import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_design_marks.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/admin_panels/presentation/admin_design_preview.dart';

import '../features/admin_panels/application/admin_fakes.dart'
    show deltaRow, okResult;
import 'mock_viewer_host.dart';

/// The start page of a mock whose screens can be marked: "Chat list" has 3 screens, "Chat" has 2.
const marksIndex =
    '<html><script type="application/json" id="sis-marks">{"v":1,"subjects":[["Chat list",3],["Chat",2]]}</script></html>';

class MarksHandleFake implements PreviewMarksHandle {
  MarksHandleFake(this.entryUri);
  @override
  final Uri entryUri;
  @override
  Future<void> get failed => Completer<void>().future;
  @override
  bool viewerCrashed = false;
  @override
  List<AdminDesignSubject>? get subjects => adminDesignSubjects(marksIndex);
  @override
  Future<void> close() async {}
}

class MarksPageHost {
  MarksPageHost({List<Override> extra = const []}) {
    h = ViewerHost(
      extra: [
        previewMarksViewProvider.overrideWithValue((uri, onMarks) {
          shown.add(uri);
          report = onMarks;
          return Text('marks page $uri');
        }),
        ...extra,
      ],
    );
    h.openWith = (p) async =>
        MarksHandleFake(Uri.parse('http://127.0.0.1:4321/t0/index.html'));
  }
  late final ViewerHost h;

  /// Every address the page was opened with.
  final shown = <Uri>[];

  /// What the page calls after a tap on Right or Wrong.
  void Function(int, String)? report;

  /// Opens the mock; the marks page must be there.
  Future<void> open(WidgetTester t) async {
    await openMock(t, h);
    // The stored marks are read before the page is shown.
    await settle(t);
    expect(
      find.textContaining('marks page'),
      findsOneWidget,
      reason: 'setup: the marks page is open',
    );
  }

  /// The page reports [marks] of subject [n]: r right, w wrong, - not marked.
  Future<void> mark(WidgetTester t, int n, String marks) async {
    report!(n, marks);
    await settle(t);
  }

  /// Lets the app answer and store.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await h.run(
        t,
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> tapSend(WidgetTester t) async {
    await t.tap(sendButton);
    await settle(t);
  }

  /// Closes the page with its Close button and opens the mock again.
  Future<void> reopen(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('admin-preview-close')));
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    expect(
      find.textContaining('marks page'),
      findsNothing,
      reason: 'setup: closed',
    );
    await openAgain(t, 'f1');
    await settle(t);
    expect(
      find.textContaining('marks page'),
      findsOneWidget,
      reason: 'setup: open again',
    );
  }

  /// The snapshot was row 1; a gap in the numbers would be asked for again.
  int _row = 1;

  /// The computer answers the send number [upSeq]: it has the marks.
  Future<void> confirm(WidgetTester t, int upSeq) async {
    _row++;
    h.repo.fetchQueue = [
      [
        deltaRow(_row, _row, cursor: _row, results: [okResult(1, upSeq)]),
      ],
    ];
    await h.run(
      t,
      () => h.container.read(adminPanelsProvider.notifier).refresh(),
    );
    await settle(t);
  }

  /// The lines about marks that were sent, each try.
  List<Map<String, Object?>> get lines => [
    for (final m in h.repo.sent)
      if ('${m['text']}'.startsWith('Chat')) m,
  ];
  final sendButton = find.byKey(const ValueKey('admin-marks-send'));
}
