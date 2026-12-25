import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_dashboard_view.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:intl/intl.dart';

import '../application/admin_fakes.dart';

int nowS() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

Map<String, Object?> base() => <String, Object?>{
  'at': nowS(),
  'cpu': 40,
  'cpu_temp': 50,
  'cpu_warm': 80,
  'cpu_hot': 100,
  'ram_used_gb': 12.2,
  'ram_total_gb': 61,
  'gpus': <Map<String, Object?>>[
    <String, Object?>{
      'name': 'GTX 1070',
      'util': 10,
      'used_gb': 6.9,
      'total_gb': 8,
      'temp': 46,
      'warm': 83,
      'hot': 96,
    },
  ],
  'disks': <Map<String, Object?>>[
    <String, Object?>{'size': '1 TB', 'temp': 61, 'warm': 82, 'hot': 85},
  ],
  'nets': <Map<String, Object?>>[
    <String, Object?>{
      'kind': 'Wi-Fi',
      'ssid': 'TestNet',
      'signal': 86,
      'rx_mbps': 0.1,
      'tx_mbps': 0,
    },
  ],
};

// ignore: constant_identifier_names
const STALE = 'No fresh status from your computer. It may be off or asleep.';
// ignore: constant_identifier_names
const NOTYET = 'Your computer has not sent these numbers yet.';

String hhmm(int at) =>
    DateFormat.Hm('en').format(DateTime.fromMillisecondsSinceEpoch(at * 1000));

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
      ],
    );
  });

  tearDown(() => container.dispose());

  Future<void> show(
    WidgetTester tester,
    Map<String, Object?>? pc, {
    String locale = 'en',
    AdminItem? extra,
    List<Object?> working = const ['a task'],
  }) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    repo.fetchQueue = [
      [
        snapRow(
          1,
          1,
          cursor: 5,
          items: [
            AdminItem(
              id: 'dashboard',
              kind: 'dashboard',
              seq: 1,
              removed: false,
              fields: {'working': working, 'sessions': [], 'stale': false},
            ),
            if (pc != null)
              AdminItem(
                id: 'pc',
                kind: 'pc',
                seq: 1,
                removed: false,
                fields: pc,
              ),
            ?extra,
          ],
        ),
      ],
    ];
    container.listen(adminPanelsProvider, (_, _) {});
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: AdminDashboardView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> updatePc(WidgetTester tester, Map<String, Object?> pc) async {
    repo.fetchQueue = [
      [
        deltaRow(
          2,
          2,
          cursor: 6,
          items: [
            AdminItem(id: 'pc', kind: 'pc', seq: 2, removed: false, fields: pc),
          ],
        ),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
  }

  Future<void> removePc(WidgetTester tester) async {
    repo.fetchQueue = [
      [
        deltaRow(
          2,
          2,
          cursor: 6,
          items: [
            AdminItem(
              id: 'pc',
              kind: 'pc',
              seq: 2,
              removed: true,
              fields: const {},
            ),
          ],
        ),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
  }

  testWidgets('1 heading and time', (WidgetTester tester) async {
    final at = nowS() - 60;
    await show(tester, base()..['at'] = at);
    final h = tester.ensureSemantics();
    expect(find.text('This PC'), findsOneWidget);
    expect(find.text('at ${hhmm(at)}'), findsOneWidget);
    expect(
      find.bySemanticsLabel('This PC, numbers from ${hhmm(at)}'),
      findsOneWidget,
    );
    h.dispose();
  });

  testWidgets('15 299 seconds old still shows', (WidgetTester tester) async {
    final at = nowS() - 297;
    await show(tester, base()..['at'] = at);
    expect(find.text('Processor'), findsOneWidget);
    expect(find.text(STALE), findsNothing);
  });

  testWidgets('15 older than five minutes shows only the stale sentence', (
    WidgetTester tester,
  ) async {
    final at = nowS() - 302;
    await show(tester, base()..['at'] = at);
    expect(find.text(STALE), findsOneWidget);
    expect(find.text('Processor'), findsNothing);
    expect(find.text('Memory'), findsNothing);
    expect(find.text('Disks'), findsNothing);
    expect(find.text('Network'), findsNothing);
    expect(find.text('40%'), findsNothing);
    expect(find.text('TestNet'), findsNothing);
    expect(find.text('This PC'), findsOneWidget);
  });

  testWidgets('15 no at is not shown as fresh', (WidgetTester tester) async {
    final pc = base()..remove('at');
    await show(tester, pc);
    expect(tester.takeException(), isNull);
    expect(find.textContaining(RegExp(r'^at ')), findsNothing);
    expect(find.text('40%'), findsNothing);
    expect(find.text('Processor'), findsNothing);
    expect(find.text(STALE), findsOneWidget);
  });

  testWidgets('22 empty Dashboard and never sent: box with the sentence', (
    WidgetTester tester,
  ) async {
    await show(tester, null, working: const []);
    expect(find.text('This PC'), findsOneWidget);
    expect(find.text(NOTYET), findsOneWidget);
  });

  testWidgets('22 empty Dashboard and old numbers: box with the sentence', (
    WidgetTester tester,
  ) async {
    await show(tester, base()..['at'] = nowS() - 600, working: const []);
    expect(find.text('This PC'), findsOneWidget);
    expect(find.text(STALE), findsOneWidget);
  });

  testWidgets('15 computer clock 3 minutes ahead', (WidgetTester tester) async {
    final at = nowS() + 180;
    await show(tester, base()..['at'] = at);
    expect(find.text('Processor'), findsOneWidget);
    expect(find.text(STALE), findsNothing);
  });

  testWidgets('15 computer clock 3 minutes behind, just sent', (
    WidgetTester tester,
  ) async {
    final at = nowS() - 180;
    await show(tester, base()..['at'] = at);
    expect(find.text('Processor'), findsOneWidget);
  });

  testWidgets('15 computer clock 3 minutes behind, 2.5 minutes old', (
    WidgetTester tester,
  ) async {
    final at = nowS() - 330;
    await show(tester, base()..['at'] = at);
    expect(find.text(STALE), findsOneWidget);
  });

  testWidgets('22 never got the numbers', (WidgetTester tester) async {
    await show(tester, null);
    expect(find.text('This PC'), findsOneWidget);
    expect(find.text(NOTYET), findsOneWidget);
    expect(find.text('Processor'), findsNothing);
    expect(find.text(STALE), findsNothing);
  });

  testWidgets('22 pc removed after it was there', (WidgetTester tester) async {
    await show(tester, base());
    await removePc(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('40%'), findsNothing);
    expect(find.text(NOTYET), findsOneWidget);
  });

  testWidgets('22 new pc replaces old numbers', (WidgetTester tester) async {
    await show(tester, base());
    final updated = Map<String, Object?>.from(base());
    updated['cpu'] = 73;
    await updatePc(tester, updated);
    expect(find.text('73%'), findsOneWidget);
    expect(find.text('40%'), findsNothing);
  });

  testWidgets('21 unknown item kind is ignored', (WidgetTester tester) async {
    final extra = AdminItem(
      id: 'future',
      kind: 'future_box',
      seq: 1,
      removed: false,
      fields: const {'at': 1},
    );
    await show(tester, base(), extra: extra);
    expect(tester.takeException(), isNull);
    expect(find.text('Processor'), findsOneWidget);
  });
}
