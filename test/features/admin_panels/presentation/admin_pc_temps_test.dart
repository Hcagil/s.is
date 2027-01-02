// ignore_for_file: unused_element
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

bool isGreen(Color c) => c.g > c.r;
bool isYellow(Color c) => c.r > 0.4 && c.g > 0.35 && c.b < 0.3;
bool isRed(Color c) => c.r > 0.8 && c.g < 0.35;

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

  testWidgets('4 cpu 79 is green', (WidgetTester tester) async {
    final pc = base()..['cpu_temp'] = 79;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-cpu-temp');
    expect(colors.length, 1);
    expect(isGreen(colors.first), isTrue);
    expect(find.text('79 °C'), findsOneWidget);
  });

  testWidgets('4 cpu 80 is yellow warm', (WidgetTester tester) async {
    final pc = base()..['cpu_temp'] = 80;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-cpu-temp');
    expect(colors.length, 1);
    expect(isYellow(colors.first), isTrue);
    expect(find.text('80 °C warm'), findsOneWidget);
  });

  testWidgets('4 cpu 99 is yellow warm', (WidgetTester tester) async {
    final pc = base()..['cpu_temp'] = 99;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-cpu-temp');
    expect(colors.length, 1);
    expect(isYellow(colors.first), isTrue);
    expect(find.text('99 °C warm'), findsOneWidget);
  });

  testWidgets('4 cpu 100 is red too hot', (WidgetTester tester) async {
    final pc = base()..['cpu_temp'] = 100;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-cpu-temp');
    expect(colors.length, 1);
    expect(isRed(colors.first), isTrue);
    expect(find.text('100 °C too hot'), findsOneWidget);
  });

  testWidgets('7 card 82 is green', (WidgetTester tester) async {
    final pc = base();
    final gpus = pc['gpus'] as List<Map<String, Object?>>;
    gpus[0]['temp'] = 82;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-gpu0-temp');
    expect(colors.length, 1);
    expect(isGreen(colors.first), isTrue);
    expect(find.text('82 °C'), findsOneWidget);
  });

  testWidgets('7 card 83 is yellow', (WidgetTester tester) async {
    final pc = base();
    final gpus = pc['gpus'] as List<Map<String, Object?>>;
    gpus[0]['temp'] = 83;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-gpu0-temp');
    expect(colors.length, 1);
    expect(isYellow(colors.first), isTrue);
    expect(find.text('83 °C warm'), findsOneWidget);
  });

  testWidgets('7 card 96 is red', (WidgetTester tester) async {
    final pc = base();
    final gpus = pc['gpus'] as List<Map<String, Object?>>;
    gpus[0]['temp'] = 96;
    await show(tester, pc);
    final colors = dots(tester, 'admin-pc-gpu0-temp');
    expect(colors.length, 1);
    expect(isRed(colors.first), isTrue);
    expect(find.text('96 °C too hot'), findsOneWidget);
  });

  testWidgets('7 each card uses its own limits', (WidgetTester tester) async {
    final pc = base();
    pc['gpus'] = <Map<String, Object?>>[
      <String, Object?>{
        'name': 'GTX 1070',
        'util': 10,
        'used_gb': 6.9,
        'total_gb': 8,
        'temp': 80,
        'warm': 83,
        'hot': 96,
      },
      <String, Object?>{
        'name': 'GTX 970',
        'util': 10,
        'used_gb': 6.9,
        'total_gb': 8,
        'temp': 80,
        'warm': 79,
        'hot': 91,
      },
    ];
    await show(tester, pc);
    final colors0 = dots(tester, 'admin-pc-gpu0-temp');
    final colors1 = dots(tester, 'admin-pc-gpu1-temp');
    expect(colors0.length, 1);
    expect(colors1.length, 1);
    expect(isGreen(colors0.first), isTrue);
    expect(isYellow(colors1.first), isTrue);
    expect(find.text('Graphics GTX 970'), findsOneWidget);
  });

  testWidgets('8 disk limits', (WidgetTester tester) async {
    final pc = base();
    pc['disks'] = <Map<String, Object?>>[
      <String, Object?>{'size': '1 TB', 'temp': 81, 'warm': 82, 'hot': 85},
      <String, Object?>{'size': '2 TB', 'temp': 82, 'warm': 82, 'hot': 85},
      <String, Object?>{'size': '4 TB', 'temp': 85, 'warm': 82, 'hot': 85},
    ];
    await show(tester, pc);
    final colors0 = dots(tester, 'admin-pc-disk0');
    final colors1 = dots(tester, 'admin-pc-disk1');
    final colors2 = dots(tester, 'admin-pc-disk2');
    expect(colors0.length, 1);
    expect(colors1.length, 1);
    expect(colors2.length, 1);
    expect(isGreen(colors0.first), isTrue);
    expect(isYellow(colors1.first), isTrue);
    expect(isRed(colors2.first), isTrue);
    expect(find.text('1 TB'), findsOneWidget);
    expect(find.text('2 TB'), findsOneWidget);
    expect(find.text('4 TB'), findsOneWidget);
  });
}
