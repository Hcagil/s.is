import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/mock_update.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'admin_questions_rig.dart';
import 'file_fakes.dart';
import 'shown_ids.dart';
import 'talk_picker_host.dart' show TalkSession;
import 'video_fakes.dart';

const linksBridge = '11111111-2222-4333-8444-555555555555';
Finder byK(String key) => find.byKey(ValueKey(key));

AdminItem dashItem({List<Map<String, int>>? approved}) => AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {
    'working': [],
    'sessions': [],
    'bridge_uid': linksBridge,
    'mock_approved': approved,
  },
);

AdminItem convOf(
  String id, {
  String? topic,
  int? histAt = 1,
  int? mat,
  int? seen,
  int seq = 1,
}) => AdminItem(
  id: 'c:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'topic': topic ?? 'Topic $id',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    'hist_at': histAt,
    'mat': mat,
    'seen': seen,
  },
);

AdminItem says(
  String conv,
  String id,
  String text, {
  String from = 'manager',
  int at = 1000,
  int seq = 2,
  Object? aid,
}) => AdminItem(
  id: 'm:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'at': at,
    'from': from,
    'text': text,
    'conv': conv,
    // the phone's own id, sent back with the owner's row
    'aid': ?aid,
  },
);

AdminItem decided(
  String id, {
  String? question,
  String answer = 'yes please',
  String state = 'answered',
  int at = 1000,
  String? conv,
  int seq = 3,
}) => AdminItem(
  id: 'd:$id',
  kind: 'decided',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'question': question ?? 'text $id',
    'answer': state == 'closed' ? '' : answer,
    'state': state,
    'at': at,
    'conv': conv,
  },
);

AdminItem gone(String itemId, String kind, {int seq = 9}) => AdminItem(
  id: itemId,
  kind: kind,
  seq: seq,
  removed: true,
  fields: const {},
);

AdminItem mockFile(
  String id,
  int n,
  String hex32, {
  int? version,
  String? conv = 'c1',
  String name = 'Login screen',
}) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(
      path: '$linksBridge/$hex32',
      name: 'mock.zip',
      mime: 'application/zip',
      conv: conv,
    ).toJson(),
    'view': 'preview',
    'mock': n,
    'mockName': name,
    'version': version,
    'kind': 'file',
    'v': 1,
  },
);

AdminItem docFile(
  String id,
  String hex32, {
  String? caption,
  String? conv = 'c1',
  int seq = 2,
}) => AdminItem(
  id: id,
  kind: 'file',
  seq: seq,
  removed: false,
  fields: {
    ...testPointer(
      path: '$linksBridge/$hex32',
      name: 'plan.pdf',
      mime: 'application/pdf',
      conv: conv,
    ).toJson(),
    'kind': 'file',
    'v': 1,
    'media': 'file',
    'caption': caption,
  },
);

class LinkSpan {
  final String text;
  final TextStyle style;
  final GestureRecognizer? recognizer;
  const LinkSpan(this.text, this.style, this.recognizer);
}

/// Tappable, underlined texts on the page in front.
List<LinkSpan> spansOnScreen(WidgetTester t) {
  final result = <LinkSpan>[];
  void walk(InlineSpan span, TextStyle above, GestureRecognizer? tap) {
    if (span is! TextSpan) return;
    final style = above.merge(span.style);
    final here = span.recognizer ?? tap;
    final text = span.text;
    if (text != null && text.isNotEmpty) {
      result.add(LinkSpan(text, style, here));
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child, style, here);
    }
  }

  for (final rich in t.widgetList<RichText>(find.byType(RichText))) {
    walk(rich.text, const TextStyle(), null);
  }
  return result;
}

List<String> linksOnScreen(WidgetTester t) {
  return spansOnScreen(t)
      .where(
        (s) =>
            s.recognizer != null &&
            s.style.decoration == TextDecoration.underline,
      )
      .map((s) => plainId(s.text))
      .toList();
}

class _NoUpdate implements MockUpdater {
  @override
  Future<bool> checkFull(String zipPath) async => true;

  @override
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  }) async => null;
}

class FakePreview implements PreviewHandle {
  FakePreview(this.entryUri);
  @override
  final Uri entryUri;
  final failedC = Completer<void>();
  @override
  Future<void> get failed => failedC.future;
  int closes = 0;
  @override
  Future<void> close() async => closes++;
}

class LinksRig {
  final q = QRig();
  late FakeAdminFileTransfer transfer;
  late MemoryAdminFileStore files;
  late DeviceFilesFake devices;
  final opened = <String>[];

  /// The real Admin Panels pages over a fake computer, with links in Talk.
  LinksRig();

  void setUp() {
    transfer = FakeAdminFileTransfer();
    files = MemoryAdminFileStore();
    devices = DeviceFilesFake();
    opened.clear();
    q.entry = true;
    q.now = DateTime.fromMillisecondsSinceEpoch(
      testNowSeconds * 1000,
      isUtc: true,
    );
    q.extra = [
      ...videoOverrides(),
      adminClockProvider.overrideWithValue(() => q.now),
      sessionControllerProvider.overrideWith(TalkSession.new),
      deviceFilesProvider.overrideWithValue(devices),
      initialAutoDownloadProvider.overrideWithValue(
        const AutoDownloadSettings(),
      ),
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(files),
      previewOpenerProvider.overrideWithValue((p) async {
        opened.add(p);
        return FakePreview(Uri.parse('http://127.0.0.1:4321/t/index.html'));
      }),
      previewViewProvider.overrideWithValue((uri) => const Text('mock view')),
      mockUpdaterProvider.overrideWithValue(_NoUpdate()),
    ];
    q.setUp();
  }

  void load(
    List<AdminItem> items, {
    List<AdminItem> files = const [],
    List<Map<String, int>>? approved,
  }) => q.repo.fetchQueue = [
    [
      snapRow(
        1,
        1,
        cursor: 5,
        items: [
          dashItem(approved: approved),
          ...items,
        ],
        files: files,
      ),
    ],
  ];

  Future<void> change(
    WidgetTester t, {
    List<AdminItem> items = const [],
    List<AdminItem> files = const [],
    String? localPath,
  }) async {
    if (localPath != null) transfer.receiveResult = Ok(localPath);
    final n = q.nextRow++;
    q.repo.fetchQueue = [
      [deltaRow(n, n, cursor: 10 + n, items: items, files: files)],
    ];
    await q.container.read(adminPanelsProvider.notifier).refresh();
    await go(t);
  }

  /// The next change from the computer, shown when it returns.
  Future<void> go(WidgetTester t, [int n = 12]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester t, {
    Size size = const Size(411, 891),
    Locale locale = const Locale('en'),
  }) => q.open(t, size: size, locale: locale);

  /// Home, the panels and the conversation [conv], in the language [locale].
  Future<void> openIn(WidgetTester t, Locale locale, String conv) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(411, 891);
    addTearDown(t.view.reset);
    await q.open(t, locale: locale, locked: true);
    await t.tap(byK('admin-bar-1'));
    await go(t);
    await tapKey(t, 'admin-conv-tile-$conv');
  }

  Future<void> talk(WidgetTester t, String conv) async {
    await q.tapTab(t, 'Talk');
    await t.tap(byK('admin-conv-tile-$conv'));
    await go(t);
    expect(
      byK('admin-talk-back'),
      findsOneWidget,
      reason: 'setup: the conversation is open',
    );
  }

  /// Taps the shown number [text], inside the widget with key [within].
  Future<void> tapLink(
    WidgetTester t,
    String text, {
    int nth = 0,
    String? within,
  }) async {
    await t.tapOnText(
      find.textRange
          .ofSubstring(
            shownId(text),
            descendentOf: within == null ? null : byK(within),
          )
          .at(nth),
    );
    await go(t);
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    await t.tap(byK(key));
    await go(t);
  }

  /// The phone's Back.
  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await go(t);
  }

  String box(WidgetTester t) {
    final editable = t.widget<EditableText>(
      find.descendant(
        of: byK('admin-talk-input'),
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
    );
    return editable.controller.text;
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(byK('admin-talk-input'), text);
    await t.pump();
  }

  /// Where the shown text containing [part] sits on the screen.
  double yOf(WidgetTester t, String part) =>
      t.getTopLeft(find.textContaining(part, findRichText: true).first).dy;

  double offsetOf(WidgetTester t, String part) => Scrollable.of(
    t.element(find.textContaining(part, findRichText: true).first),
  ).position.pixels;

  List<Object?> get sentKinds => [for (final m in q.repo.sent) m['kind']];
}
