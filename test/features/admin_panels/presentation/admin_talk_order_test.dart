import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

final now = DateTime.now();
DateTime day(int back, int h, int m) =>
    DateTime(now.year, now.month, now.day - back, h, m);
int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

/// Builds the widget under test inside a MaterialApp with the required
/// providers and theme.  The optional [size] can be used to override the
/// logical size of the view for tests that need a specific screen size.
Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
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
  // open the Admin Panels route
  await tester.tap(find.byKey(const ValueKey('base-open')));
  await tester.pumpAndSettle();
}

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
}

class _Fixed extends AdminFilesController {
  _Fixed(this.entries);
  final List<AdminFileEntry> entries;
  @override
  List<AdminFileEntry> build() => entries;
}

/// Helper to create a conversation item.
AdminItem convItem(String id, {int? histAt, int? histN, bool? full, int? n}) =>
    AdminItem(
      id: 'c:$id',
      kind: 'talk',
      seq: 1,
      removed: false,
      fields: {
        'id': id,
        'topic': 'Topic $id',
        'at': 1000,
        'unread': false,
        'waiting': 0,
        'conv': true,
        'hist_at': ?histAt,
        'hist_n': ?histN,
        'full': ?full,
        'n': ?n,
      },
    );

/// Helper to create a message item.
AdminItem msg(
  String id, {
  required int at,
  int? sent,
  int? seq,
  String from = 'owner',
  String text = 'hello',
  int itemSeq = 2,
}) => AdminItem(
  id: 'm:$id',
  kind: 'talk',
  seq: itemSeq,
  removed: false,
  fields: {
    'id': id,
    'at': at,
    'from': from,
    'text': text,
    'conv': 'c1',
    'sent': ?sent,
    'seq': ?seq,
  },
);

/// Finder for the conversation tile.
Finder tileOf(String id) => find.byKey(ValueKey('admin-conv-tile-$id'));

/// Helper to open the Talk list.
Future<void> openTalk(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('admin-bottom-bar')),
      matching: find.text('Talk'),
    ),
  );
  await tester.pumpAndSettle();
}

/// Helper to open a conversation.
Future<void> openConv(WidgetTester tester, String id) async {
  await tester.tap(tileOf(id));
  await tester.pumpAndSettle();
}

/// Long date format helper.
String long(DateTime d, String loc) => d.year == now.year
    ? DateFormat.MMMMd(loc).format(d)
    : DateFormat.yMMMMd(loc).format(d);

void main() {
  late ProviderContainer container;
  late FakeAdminRepository repo;
  late List<AdminFileEntry> files;

  setUpAll(() async {
    await initializeDateFormatting('tr');
    await initializeDateFormatting('en');
  });

  ProviderContainer make() => ProviderContainer(
    overrides: [
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      sessionControllerProvider.overrideWith(_SignedIn.new),
      adminFilesProvider.overrideWith(() => _Fixed(files)),
      adminFileTransferProvider.overrideWithValue(FakeAdminFileTransfer()),
      adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
    ],
  );

  setUp(() {
    repo = FakeAdminRepository();
    files = [];
    container = make();
  });

  /// Unmounts the screen so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });
  }

  /// Prepare initial snapshot with the given items.
  Future<void> prepareInitial(List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
  }

  // --------------------------------------------------------------------------
  // O1: order follows the sent time, not the received time
  scene('O1 order follows the sent time, not the received time', (
    tester,
  ) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg(
        'a',
        at: secs(day(0, 10, 30)),
        sent: secs(day(0, 10, 0)),
        text: 'A',
        itemSeq: 2,
      ),
      msg(
        'b',
        at: secs(day(0, 10, 10)),
        sent: secs(day(0, 10, 20)),
        text: 'B',
        itemSeq: 3,
      ),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;

    expect(top('admin-msg-a'), lessThan(top('admin-msg-b')));
  });

  // --------------------------------------------------------------------------
  // O2: same second, lower running number comes first even when listed later
  scene(
    'O2 same second: lower running number comes first even when listed later',
    (tester) async {
      await prepareInitial([
        convItem('c1', histAt: 1),
        msg(
          'c',
          at: secs(day(0, 11, 0)),
          sent: secs(day(0, 11, 0)),
          seq: 8,
          text: 'C',
          itemSeq: 2,
        ),
        msg(
          'd',
          at: secs(day(0, 11, 0)),
          sent: secs(day(0, 11, 0)),
          seq: 7,
          text: 'D',
          itemSeq: 3,
        ),
      ]);
      files = [];
      container = make();
      await _pump(tester, container, size: const Size(800, 1600));
      await openTalk(tester);
      await openConv(tester, 'c1');

      double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;

      expect(top('admin-msg-d'), lessThan(top('admin-msg-c')));
    },
  );

  // --------------------------------------------------------------------------
  // O3: same second, lower running number comes first when listed first
  scene('O3 same second: lower running number comes first when listed first', (
    tester,
  ) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg(
        'e',
        at: secs(day(0, 11, 0)),
        sent: secs(day(0, 11, 0)),
        seq: 7,
        text: 'E',
        itemSeq: 2,
      ),
      msg(
        'f',
        at: secs(day(0, 11, 0)),
        sent: secs(day(0, 11, 0)),
        seq: 8,
        text: 'F',
        itemSeq: 3,
      ),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;

    expect(top('admin-msg-e'), lessThan(top('admin-msg-f')));
  });

  // --------------------------------------------------------------------------
  // O4: a sent file is one item in its place
  scene('O4 a sent file is one item in its place', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg(
        'p1',
        at: secs(day(0, 9, 0)),
        sent: secs(day(0, 9, 0)),
        text: 'before',
        itemSeq: 2,
      ),
      AdminItem(
        id: 'm:l1',
        kind: 'talk',
        seq: 3,
        removed: false,
        fields: {
          'id': 'l1',
          'at': secs(day(0, 9, 10)),
          'sent': secs(day(0, 9, 10)),
          'from': 'owner',
          'text': 'Phone note ZED',
          'conv': 'c1',
          'file_id': 'abc',
        },
      ),
      msg(
        'p2',
        at: secs(day(0, 9, 20)),
        sent: secs(day(0, 9, 20)),
        text: 'after',
        itemSeq: 4,
      ),
    ]);
    files = [
      AdminFileEntry(
        id: 'uabc',
        dir: AdminFileDir.up,
        name: 'a.pdf',
        size: 100,
        state: AdminFileState.sent,
        at: day(0, 9, 10).millisecondsSinceEpoch,
        conv: 'c1',
        localPath: '/tmp/out/a.pdf',
      ),
    ];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;

    expect(find.byKey(const ValueKey('admin-msg-l1')), findsNothing);
    expect(find.text('Phone note ZED'), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-file-bubble-uabc')),
      findsOneWidget,
    );
    expect(top('admin-msg-p1'), lessThan(top('admin-file-bubble-uabc')));
    expect(top('admin-file-bubble-uabc'), lessThan(top('admin-msg-p2')));
  });
}
