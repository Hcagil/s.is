import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/application/admin_entry_provider.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_seen_store.dart';
import 'package:sis/features/admin_panels/presentation/admin_entry_button.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import 'spy_admin_draft_store.dart';

/// Builds the widget under test inside a MaterialApp with the required
/// providers and theme.  The optional [size] can be used to override the
/// logical size of the view for tests that need a specific screen size.
Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  Size? size,
  bool entry = false,
  bool atHome = false,
}) async {
  if (size != null) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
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
            appBar: AppBar(actions: entry ? const [AdminEntryButton()] : null),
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
  if (atHome) return;
  // open the Admin Panels route
  await tester.tap(find.byKey(const ValueKey('base-open')));
  await tester.pumpAndSettle();
}

class QRig {
  late FakeAdminRepository repo;
  late ProviderContainer container;
  late SpyAdminDraftStore spy;

  /// More overrides for the container; set it before setUp() is called again.
  List<Override> extra = const [];

  /// Mounts the entry button under the panels, as the home screen does: it
  /// keeps fetching while the panels are left or wait for the unlock.
  bool entry = false;

  /// With [entry]: the app itself asks the server who the owner is, as at home;
  /// when false, the answer is yes without asking.
  bool realEntry = false;

  /// The theme the panels are pumped with.
  Brightness brightness = Brightness.light;

  /// The app's clock when [useClock] was called.
  DateTime now = DateTime.utc(2026, 1, 1, 12);
  int nextRow = 2;

  late AdminSeenStore seen;
  late FakeAdminSnapshotStore snaps;
  late FakeAdminUnlock unlock;

  ProviderContainer _build() => ProviderContainer(
    overrides: [
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(unlock),
      adminSnapshotStoreProvider.overrideWithValue(snaps),
      adminDraftStoreProvider.overrideWithValue(spy),
      adminSeenStoreProvider.overrideWithValue(seen),
      if (entry && !realEntry)
        adminEntryProvider.overrideWith((ref) async => true),
      ...extra,
    ],
  );

  void setUp({Map<String, String>? drafts}) {
    repo = FakeAdminRepository();
    spy = SpyAdminDraftStore(drafts);
    seen = MemoryAdminSeenStore();
    snaps = FakeAdminSnapshotStore();
    unlock = FakeAdminUnlock();
    container = _build();
    nextRow = 2;
  }

  /// Closes the app and starts it again on the same stored data (a new
  /// container with the same stores). Set repo.fetchQueue (via load) first.
  Future<void> restart(
    WidgetTester tester, {
    Size? size,
    Locale locale = const Locale('en'),
    bool killed = false,
    bool locked = false,
    bool atHome = false,
  }) async {
    final disk = Map.of(spy.saved);
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    // A killed process runs no dispose: only what was stored before counts.
    if (killed) spy = SpyAdminDraftStore(disk);
    container = _build();
    await open(
      tester,
      size: size,
      locale: locale,
      locked: locked,
      atHome: atHome,
    );
  }

  /// A new container on the current fakes, before the app is opened.
  void rebuild() {
    container.dispose();
    container = _build();
  }

  /// Like [setUp], with a clock that only [advance] moves.
  void useClock() {
    now = DateTime.utc(2026, 1, 1, 12);
    extra = [adminClockProvider.overrideWithValue(() => now)];
    setUp();
  }

  /// Lets [d] pass on the clock and for the timers.
  Future<void> advance(WidgetTester t, Duration d) async {
    now = now.add(d);
    await t.pump(d);
    await t.pumpAndSettle();
  }

  /// The next fetch brings a whole new list. A new row number each time: an
  /// old one would be ignored.
  void loadFresh(
    List<AdminItem> items, {
    List<AdminAnswerResult> results = const [],
  }) {
    final n = nextRow++;
    repo.fetchQueue = [
      [
        snapRow(
          n,
          n,
          snapId: 's$n',
          cursor: 10 + n,
          items: items,
          results: results,
        ),
      ],
    ];
  }

  void toBackground(WidgetTester t) {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void toForeground(WidgetTester t) {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      addTearDown(() {
        if (tester.binding.lifecycleState == AppLifecycleState.paused) {
          toForeground(tester);
        }
      });
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      container.dispose();
    });
  }

  AdminItem q(
    String id, {
    String topic = '',
    String sub = '',
    String? conv,
    int? at,
    List<String> answers = const ['a', 'b'],
    String? question,
    String? kind,
    int? rec,
    bool waiting = false,
    String? ctx,
    int seq = 1,
  }) {
    final fields = <String, dynamic>{
      'id': id,
      'question': question ?? 'text $id',
      'answers': answers,
    };
    if (topic.isNotEmpty) fields['topic'] = topic;
    if (sub.isNotEmpty) fields['sub'] = sub;
    if (conv != null) fields['conv'] = conv;
    if (at != null) fields['at'] = at;
    if (kind != null) fields['kind'] = kind;
    if (rec != null) fields['rec'] = rec;
    if (waiting) fields['state'] = 'waiting';
    if (ctx != null) fields['ctx'] = ctx;
    return AdminItem(
      id: 'q:$id',
      kind: 'question',
      seq: seq,
      removed: false,
      fields: fields,
    );
  }

  AdminItem convItem(String id) => AdminItem(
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
      'hist_at': 1,
    },
  );

  void load(List<AdminItem> items) {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
  }

  /// With [locked] the unlock is refused, so no panel can be chosen. With
  /// [atHome] the panels stay closed.
  Future<void> open(
    WidgetTester tester, {
    Size? size,
    Locale locale = const Locale('en'),
    bool locked = false,
    bool atHome = false,
  }) async {
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await _pump(
      tester,
      container,
      size: size,
      locale: locale,
      brightness: brightness,
      entry: entry,
      atHome: atHome,
    );
    if (locked || atHome) return;
    await tapTab(tester, 'Questions');
    expect(
      Theme.of(tester.element(find.byType(Scaffold).last)).brightness,
      brightness,
      reason: 'the panels are really ${brightness.name}',
    );
  }

  Future<void> deliver(
    WidgetTester t,
    List<AdminAnswerResult> results, {
    List<AdminItem> items = const [],
  }) async {
    final id = nextRow++;
    repo.fetchQueue = [
      [deltaRow(id, id, cursor: 10 + id, items: items, results: results)],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> tapTab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Opens the page of question [id] from the list.
  Future<void> openRow(WidgetTester t, String id) async {
    await t.tap(find.text('text $id'));
    await t.pumpAndSettle();
  }

  /// Taps the answer card [label] and waits for the 300 ms advance.
  Future<void> pick(WidgetTester t, String label) async {
    await t.tap(find.text(label));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> tapBack(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('admin-questions-back')));
    await t.pumpAndSettle();
  }

  /// Types [text] into the write box of [id] and taps its Save.
  Future<void> writeAndSave(WidgetTester t, String id, String text) async {
    await t.enterText(find.byKey(ValueKey('admin-question-text-$id')), text);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.byKey(ValueKey('admin-question-save-$id')));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Finder _sendBtn(String key) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  /// Whether the Send button under [key] can be tapped.
  bool sendOn(WidgetTester t, String key) =>
      t.widget<ButtonStyleButton>(_sendBtn(key)).onPressed != null;

  /// 'green' (plain colour), 'blue' (gradient) or 'grey' (disabled look).
  String sendLook(WidgetTester t, String key) {
    final d = find
        .descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(DecoratedBox),
        )
        .evaluate()
        .map((e) => (e.widget as DecoratedBox).decoration)
        .whereType<BoxDecoration>()
        .first;
    if (d.gradient != null) return 'blue';
    return d.color != null ? 'green' : 'grey';
  }
}
