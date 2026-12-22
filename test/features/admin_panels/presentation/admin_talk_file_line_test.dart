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

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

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

final _phoneFile = AdminFileEntry(
  id: 'uabc',
  dir: AdminFileDir.up,
  name: 'a.pdf',
  size: 100,
  state: AdminFileState.sent,
  at: 1797508800,
  conv: 'c1',
  localPath: '/tmp/in/a.pdf',
);

void main() {
  late ProviderContainer container;
  late FakeAdminRepository repo;

  setUp(() {
    repo = FakeAdminRepository();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        adminFilesProvider.overrideWith(() => _Fixed([_phoneFile])),
        adminFileTransferProvider.overrideWithValue(FakeAdminFileTransfer()),
        adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
      ],
    );
  });

  // Unmounts the screen so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });
  }

  /// Helper to create a conversation item.
  AdminItem convItem(
    String id, {
    int? histAt,
    int? histN,
    bool? full,
    int? n,
  }) => AdminItem(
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

  /// Finder for the conversation tile.
  Finder tileOf(String id) => find.byKey(ValueKey('admin-conv-tile-$id'));

  /// Prepare initial snapshot with the given items.
  Future<void> prepareInitial(List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
  }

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

  /// Helper: line with a file.
  AdminItem lineWithFile(String from) => AdminItem(
    id: 'm:l1',
    kind: 'talk',
    seq: 2,
    removed: false,
    fields: {
      'id': 'l1',
      'at': 1000,
      'from': from,
      'text': 'Phone note ZED',
      'conv': 'c1',
      'file_id': 'abc',
    },
  );

  scene('an owner line merged into its file card counts as held', (
    tester,
  ) async {
    AdminItem plain(String id) => AdminItem(
      id: 'm:$id',
      kind: 'talk',
      seq: 2,
      removed: false,
      fields: {
        'id': id,
        'at': 1000,
        'from': 'manager',
        'text': 'hello $id',
        'conv': 'c1',
      },
    );
    await prepareInitial([
      convItem('c1', histAt: 1, histN: 3, full: true, n: 3),
      plain('m1'),
      plain('m2'),
      lineWithFile('owner'),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.byKey(const ValueKey('admin-msg-l1')), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-file-bubble-uabc')),
      findsOneWidget,
    );
    expect(repo.sent.where((m) => m['kind'] == 'history'), isEmpty);
  });

  scene('non-owner line with a fileId keeps its text', (tester) async {
    await prepareInitial([convItem('c1', histAt: 1), lineWithFile('manager')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.text('Phone note ZED'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-msg-l1')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('admin-file-bubble-uabc')),
      findsOneWidget,
    );
  });

  scene('owner line with a fileId merges into its file card', (tester) async {
    await prepareInitial([convItem('c1', histAt: 1), lineWithFile('owner')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.byKey(const ValueKey('admin-msg-l1')), findsNothing);
    expect(find.text('Phone note ZED'), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-file-bubble-uabc')),
      findsOneWidget,
    );
  });
}
