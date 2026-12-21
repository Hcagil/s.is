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

  scene('his text bubble shows its time', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('m1', at: secs(day(0, 8, 49)), sent: secs(day(0, 8, 49))),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-msg-m1')),
        matching: find.text('08:49'),
      ),
      findsOneWidget,
    );
  });

  scene('my text bubble shows its time', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('m2', at: secs(day(0, 9, 5)), from: 'manager'),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-msg-m2')),
        matching: find.text('09:05'),
      ),
      findsOneWidget,
    );
  });

  scene('a file card shows its time', (tester) async {
    await prepareInitial([convItem('c1', histAt: 1)]);
    files = [
      AdminFileEntry(
        id: 'f9',
        dir: AdminFileDir.down,
        name: 'b.pdf',
        size: 100,
        state: AdminFileState.ready,
        at: day(0, 9, 15).millisecondsSinceEpoch,
        conv: 'c1',
        localPath: '/tmp/in/b.pdf',
      ),
    ];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-file-bubble-f9')),
        matching: find.text('09:15'),
      ),
      findsOneWidget,
    );
  });

  scene('time is the sent time, not the received time', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('m3', at: secs(day(0, 8, 51)), sent: secs(day(0, 8, 49))),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-msg-m3')),
        matching: find.text('08:49'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-msg-m3')),
        matching: find.text('08:51'),
      ),
      findsNothing,
    );
  });

  scene('an old message without sent keeps its time', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('m4', at: secs(day(0, 7, 30))),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-msg-m4')),
        matching: find.text('07:30'),
      ),
      findsOneWidget,
    );
  });

  scene('his file on the right, the computer\'s on the left', (tester) async {
    await prepareInitial([convItem('c1', histAt: 1)]);
    files = [
      AdminFileEntry(
        id: 'u1',
        dir: AdminFileDir.up,
        name: 'a.pdf',
        size: 100,
        state: AdminFileState.sent,
        at: day(0, 9, 0).millisecondsSinceEpoch,
        conv: 'c1',
        localPath: '/tmp/out/a.pdf',
      ),
      AdminFileEntry(
        id: 'f2',
        dir: AdminFileDir.down,
        name: 'b.pdf',
        size: 100,
        state: AdminFileState.ready,
        at: day(0, 9, 1).millisecondsSinceEpoch,
        conv: 'c1',
        localPath: '/tmp/in/b.pdf',
      ),
    ];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    final u1 = tester.getCenter(
      find.byKey(const ValueKey('admin-file-bubble-u1')),
    );
    final f2 = tester.getCenter(
      find.byKey(const ValueKey('admin-file-bubble-f2')),
    );
    expect(u1.dx, greaterThan(f2.dx));
  });

  scene('day lines in English', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('d0', at: secs(day(0, 8, 0)), sent: secs(day(0, 8, 0))),
      msg('d1', at: secs(day(1, 8, 0)), sent: secs(day(1, 8, 0)), itemSeq: 3),
      msg('d2', at: secs(day(2, 12, 0)), sent: secs(day(2, 12, 0)), itemSeq: 4),
      msg(
        'd3',
        at: secs(DateTime(now.year - 1, 12, 18, 12)),
        sent: secs(DateTime(now.year - 1, 12, 18, 12)),
        itemSeq: 5,
      ),
    ]);
    files = [];
    container = make();
    await _pump(tester, container, size: const Size(800, 1600));
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text(long(day(2, 12, 0), 'en')), findsOneWidget);
    expect(find.text('December 18, ${now.year - 1}'), findsOneWidget);
  });

  scene('day lines stay English on a Turkish phone', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 1),
      msg('d0', at: secs(day(0, 8, 0)), sent: secs(day(0, 8, 0))),
      msg('d1', at: secs(day(1, 8, 0)), sent: secs(day(1, 8, 0)), itemSeq: 3),
      msg('d2', at: secs(day(2, 12, 0)), sent: secs(day(2, 12, 0)), itemSeq: 4),
      msg(
        'd3',
        at: secs(DateTime(now.year - 1, 12, 18, 12)),
        sent: secs(DateTime(now.year - 1, 12, 18, 12)),
        itemSeq: 5,
      ),
    ]);
    files = [];
    container = make();
    await _pump(
      tester,
      container,
      locale: const Locale('tr'),
      size: const Size(800, 1600),
    );
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text(long(day(2, 12, 0), 'en')), findsOneWidget);
    expect(find.text('December 18, ${now.year - 1}'), findsOneWidget);
  });
}
