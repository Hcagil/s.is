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
  String conv = 'c1',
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
    'conv': conv,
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

/// Finder for a text inside a conversation tile.
Finder inTile(String conv, String text) =>
    find.descendant(of: tileOf(conv), matching: find.text(text));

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
  // L1: a row shows today's last message as HH:mm
  scene('L1 a row shows today\'s last message as HH:mm', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('a1', at: secs(day(0, 7, 0)), sent: secs(day(0, 7, 0)), itemSeq: 2),
      msg('a2', at: secs(day(0, 8, 49)), sent: secs(day(0, 8, 49)), itemSeq: 3),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    expect(inTile('c1', '08:49'), findsOneWidget);
    expect(inTile('c1', '07:00'), findsNothing);
  });

  // --------------------------------------------------------------------------
  // L2: a row shows Yesterday
  scene('L2 a row shows Yesterday', (tester) async {
    await prepareInitial([
      convItem('c2', histAt: 1),
      msg(
        'b1',
        conv: 'c2',
        at: secs(day(1, 15, 0)),
        sent: secs(day(1, 15, 0)),
        itemSeq: 2,
      ),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    expect(inTile('c2', 'Yesterday'), findsOneWidget);
  });

  // --------------------------------------------------------------------------
  // L3: an older row shows day and short month
  // The year is written only for another year: ten days ago is last year in
  // early January, so the second row pins the other-year form on every day.
  for (final (name, sentAt) in [
    ('L3 an older row shows day and short month', day(10, 12, 0)),
    ('L3 a row from another year shows the year', day(400, 12, 0)),
  ]) {
    scene(name, (tester) async {
      await prepareInitial([
        convItem('c3', histAt: 1),
        msg(
          'c1m',
          conv: 'c3',
          at: secs(sentAt),
          sent: secs(sentAt),
          itemSeq: 2,
        ),
      ]);
      files = [];
      container = make();
      await _pump(tester, container, size: const Size(800, 1600));
      await openTalk(tester);
      final pattern = sentAt.year == now.year ? 'd MMM' : 'd MMM yyyy';
      final expected = DateFormat(pattern, 'en').format(sentAt);
      expect(inTile('c3', expected), findsOneWidget);
    });
  }

  // --------------------------------------------------------------------------
  // L4: the row uses the sent time
  scene('L4 the row uses the sent time', (tester) async {
    await prepareInitial([
      convItem('c4', histAt: 1),
      msg(
        'd1',
        conv: 'c4',
        at: secs(day(0, 0, 0)) + 30,
        sent: secs(day(1, 23, 59)),
        itemSeq: 2,
      ),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    expect(inTile('c4', 'Yesterday'), findsOneWidget);
    expect(inTile('c4', '00:00'), findsNothing);
  });
}
