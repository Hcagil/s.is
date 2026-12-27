import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_dashboard_view.dart';
import 'package:sis/l10n/app_localizations.dart';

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

List<Color> dots(WidgetTester t, String key) => t
    .widgetList<DecoratedBox>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(DecoratedBox),
      ),
    )
    .map((d) => d.decoration)
    .whereType<BoxDecoration>()
    .where((d) => d.shape == BoxShape.circle)
    .map((d) => d.color!)
    .toList();

List<Color> fills(WidgetTester t, String key) => t
    .widgetList<ColoredBox>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(ColoredBox),
      ),
    )
    .map((c) => c.color)
    .toList();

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
    Map<String, Object?> pc, {
    String locale = 'en',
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
              fields: const {'working': [], 'sessions': [], 'stale': false},
            ),
            AdminItem(id: 'pc', kind: 'pc', seq: 1, removed: false, fields: pc),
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

  // 12 word beside the colour, warm
  testWidgets('12 word beside the colour, warm', (WidgetTester tester) async {
    final pc = base()..['cpu_temp'] = 97;
    await show(tester, pc);
    expect(find.text('97 °C warm'), findsOneWidget);
    final h = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel('Processor, 97 degrees, warm'),
      findsOneWidget,
    );
    h.dispose();
  });

  // 12 word beside the colour, too hot
  testWidgets('12 word beside the colour, too hot', (
    WidgetTester tester,
  ) async {
    final pc = base()..['cpu_temp'] = 101;
    await show(tester, pc);
    expect(find.text('101 °C too hot'), findsOneWidget);
    final h = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel('Processor, 101 degrees, too hot'),
      findsOneWidget,
    );
    h.dispose();
  });

  // 13 missing temperature
  testWidgets('13 missing temperature', (WidgetTester tester) async {
    final pc = Map<String, Object?>.from(base());
    pc.remove('cpu_temp');
    final gpus = pc['gpus'] as List<Map<String, Object?>>;
    gpus[0].remove('temp');
    await show(tester, pc);
    for (final row in ['admin-pc-cpu-temp', 'admin-pc-gpu0-temp']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(row)),
          matching: find.text('no reading'),
        ),
        findsOneWidget,
      );
      expect(dots(tester, row), isEmpty);
      final h = tester.ensureSemantics();
      if (row == 'admin-pc-cpu-temp') {
        expect(
          find.bySemanticsLabel('Processor, temperature: no reading'),
          findsOneWidget,
        );
      } else {
        expect(
          find.bySemanticsLabel('Graphics GTX 1070, temperature: no reading'),
          findsOneWidget,
        );
      }
      h.dispose();
    }
  });

  // 13 missing load
  testWidgets('13 missing load', (WidgetTester tester) async {
    final pc = Map<String, Object?>.from(base());
    pc.remove('cpu');
    final gpus = pc['gpus'] as List<Map<String, Object?>>;
    gpus[0].remove('util');
    await show(tester, pc);
    for (final row in ['admin-pc-cpu-busy', 'admin-pc-gpu0-busy']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey(row)),
          matching: find.text('no reading'),
        ),
        findsOneWidget,
      );
      expect(fills(tester, row), isEmpty);
      final h = tester.ensureSemantics();
      if (row == 'admin-pc-cpu-busy') {
        expect(
          find.bySemanticsLabel('Processor, use: no reading'),
          findsOneWidget,
        );
      } else {
        expect(
          find.bySemanticsLabel('Graphics GTX 1070, use: no reading'),
          findsOneWidget,
        );
      }
      h.dispose();
    }
  });

  // 14 part without own limit
  testWidgets('14 part without own limit', (WidgetTester tester) async {
    final pc = Map<String, Object?>.from(base());
    pc.remove('cpu_warm');
    pc.remove('cpu_hot');
    pc['cpu_temp'] = 120;
    await show(tester, pc);
    expect(find.text('120 °C'), findsOneWidget);
    expect(dots(tester, 'admin-pc-cpu-temp'), isEmpty);
    final h = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Processor, 120 degrees'), findsOneWidget);
    h.dispose();
  });
}
