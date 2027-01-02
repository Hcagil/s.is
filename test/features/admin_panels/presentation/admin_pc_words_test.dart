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

  // 3 processor busy with a bar
  testWidgets('3 processor busy with a bar', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-pc-cpu-busy')),
        matching: find.text('40%'),
      ),
      findsOneWidget,
    );
    expect(fills(tester, 'admin-pc-cpu-busy'), isNotEmpty);
    expect(dots(tester, 'admin-pc-cpu-busy'), isEmpty);
  });

  // 11 busy bars keep one colour at every value
  testWidgets('11 busy bars keep one colour at every value', (
    WidgetTester tester,
  ) async {
    final pc = base();
    await show(tester, pc);
    final initialColor = fills(tester, 'admin-pc-cpu-busy').first;
    for (final cpu in [10, 70, 95]) {
      final updated = Map<String, Object?>.from(pc);
      updated['cpu'] = cpu;
      await updatePc(tester, updated);
      expect(fills(tester, 'admin-pc-cpu-busy').first, equals(initialColor));
    }
  });

  // 5 memory bar percent and amount
  testWidgets('5 memory bar percent and amount', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-pc-mem')),
        matching: find.text('20%'),
      ),
      findsOneWidget,
    );
    expect(find.text('12.2 of 61 GB'), findsOneWidget);
    expect(fills(tester, 'admin-pc-mem'), isNotEmpty);
  });

  // 6 graphics card name, busy, bar, memory
  testWidgets('6 graphics card name, busy, bar, memory', (
    WidgetTester tester,
  ) async {
    final pc = base();
    await show(tester, pc);
    expect(find.text('Graphics GTX 1070'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('Memory 6.9 of 8 GB'), findsOneWidget);
    expect(fills(tester, 'admin-pc-gpu0-busy'), isNotEmpty);
  });

  // 9 network name signal and speeds
  testWidgets('9 network name signal and speeds', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc);
    expect(find.text('TestNet'), findsOneWidget);
    expect(find.text('Signal 86%'), findsOneWidget);
    expect(find.text('Down 0.1 · up 0.0 Mbps'), findsOneWidget);
  });

  // 19 Turkish words and numbers
  testWidgets('19 Turkish words and numbers', (WidgetTester tester) async {
    final pc = base()..['cpu_temp'] = 97;
    await show(tester, pc, locale: 'tr');
    final texts = [
      'Bu bilgisayar',
      'İşlemci',
      'Bellek',
      'Ekran kartı GTX 1070',
      'Diskler',
      'Ağ',
      'Kullanım',
      'Sıcaklık',
      'Dolu',
      '%40',
      '%20',
      '12,2/61 GB',
      'Bellek 6,9/8 GB',
      '97 °C sıcak',
      'Sinyal %86',
      'İndirme 0,1 · yükleme 0,0 Mbps',
    ];
    for (final txt in texts) {
      expect(find.text(txt), findsWidgets);
    }
  });

  // 19 Turkish other words
  testWidgets('19 Turkish other words', (WidgetTester tester) async {
    final pc = base();
    // cpu_temp 101
    pc['cpu_temp'] = 101;
    // gpu without temp
    final gpus = pc['gpus'] as List<Map<String, Object?>>;
    gpus[0].remove('temp');
    // nets Cable
    pc['nets'] = <Map<String, Object?>>[
      <String, Object?>{'kind': 'Cable', 'rx_mbps': 1, 'tx_mbps': 1},
    ];
    await show(tester, pc, locale: 'tr');
    expect(find.text('101 °C aşırı sıcak'), findsOneWidget);
    expect(find.text('ölçüm yok'), findsOneWidget);
    expect(find.text('Kablo'), findsOneWidget);

    // nets empty
    pc['nets'] = <Map<String, Object?>>[];
    await show(tester, pc, locale: 'tr');
    expect(find.text('Ağ bağlantısı yok'), findsOneWidget);
  });

  // screen reader English
  testWidgets('screen reader English', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc);
    final h = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Processor, busy 40%'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Processor, 50 degrees, normal'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Memory, 20% used'), findsOneWidget);
    expect(find.bySemanticsLabel('12.2 of 61 gigabytes used'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Graphics GTX 1070, busy 10%'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Graphics GTX 1070, 46 degrees, normal'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Graphics GTX 1070, memory 6.9 of 8 gigabytes'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('1 TB disk, 61 degrees, normal'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Network TestNet, signal 86%'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Download 0.1, upload 0.0 megabits per second'),
      findsOneWidget,
    );
    h.dispose();
  });

  // screen reader Turkish
  testWidgets('screen reader Turkish', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc, locale: 'tr');
    final h = tester.ensureSemantics();
    expect(find.bySemanticsLabel('İşlemci, kullanım %40'), findsOneWidget);
    expect(
      find.bySemanticsLabel('İşlemci, sıcaklık 50 derece, normal'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Bellek, %20 dolu'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Dolu 12,2 gigabayt, toplam 61 gigabayt'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Ekran kartı GTX 1070, kullanım %10'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Ekran kartı GTX 1070, sıcaklık 46 derece, normal'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Ekran kartı GTX 1070, bellek 6,9 gigabayt, toplam 8 gigabayt',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Disk 1 TB, sıcaklık 61 derece, normal'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Ağ TestNet, sinyal %86'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'İndirme saniyede 0,1 megabit, yükleme saniyede 0,0 megabit',
      ),
      findsOneWidget,
    );
    h.dispose();
  });
}
