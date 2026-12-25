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
    List<Object?> sessions = const [],
    double scale = 1,
    String locale = 'en',
  }) async {
    tester.view.physicalSize = const Size(360, 4000);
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
              fields: {'working': [], 'sessions': sessions, 'stale': false},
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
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

  testWidgets('0 nothing in the box can be tapped', (
    WidgetTester tester,
  ) async {
    final pc = base();
    await show(tester, pc);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-pc-box')),
        matching: find.byType(InkWell),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-pc-box')),
        matching: find.byType(GestureDetector),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-pc-box')),
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-pc-box')),
        matching: find.byType(RawGestureDetector),
      ),
      findsNothing,
    );
  });

  testWidgets('2 order of parts', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc);
    final parts = [
      'Processor',
      'Memory',
      'Graphics GTX 1070',
      'Disks',
      'Network',
    ];
    final positions = parts
        .map((p) => tester.getTopLeft(find.text(p)).dy)
        .toList();
    for (var i = 0; i < positions.length - 1; i++) {
      expect(positions[i] < positions[i + 1], isTrue);
    }
  });

  testWidgets('2 box after Context size', (WidgetTester tester) async {
    final pc = base();
    final session = {
      'name': 'Session Alpha',
      'ctx': 120,
      'counts': {'running': 1, 'review': 0, 'blocked': 0, 'pending': 0},
      'rows': [],
      'todo': [],
    };
    await show(tester, pc, sessions: [session]);
    final contextDy = tester.getTopLeft(find.text('Context size')).dy;
    final pcDy = tester.getTopLeft(find.text('This PC')).dy;
    expect(contextDy < pcDy, isTrue);
  });

  testWidgets('2 pc alone is not empty', (WidgetTester tester) async {
    final pc = base();
    await show(tester, pc);
    expect(find.text('Nothing open'), findsNothing);
    expect(find.text('Processor'), findsOneWidget);
  });

  testWidgets('9 two networks', (WidgetTester tester) async {
    final pc = base();
    final nets = [
      {
        'kind': 'Wi-Fi',
        'ssid': 'Abcdefghij-Abcdefghij-Abcdefghij',
        'signal': 86,
        'rx_mbps': 0.1,
        'tx_mbps': 0,
      },
      {'kind': 'Cable', 'rx_mbps': 940.3, 'tx_mbps': 12},
    ];
    pc['nets'] = nets;
    await show(tester, pc);
    expect(find.text('Abcdefghij-Abcdefghij-Abcdefghij'), findsOneWidget);
    expect(find.text('Cable'), findsOneWidget);
    expect(find.text('Down 940.3 · up 12.0 Mbps'), findsOneWidget);
    final ssidDy = tester
        .getTopLeft(find.text('Abcdefghij-Abcdefghij-Abcdefghij'))
        .dy;
    final cableDy = tester.getTopLeft(find.text('Cable')).dy;
    expect(ssidDy < cableDy, isTrue);
  });

  testWidgets('10 no network', (WidgetTester tester) async {
    final pc = base();
    pc['nets'] = <Map<String, Object?>>[];
    await show(tester, pc);
    expect(find.text('No network'), findsOneWidget);
    expect(find.text('Signal 86%'), findsNothing);
  });

  testWidgets('17 long network name one line with ellipsis', (
    WidgetTester tester,
  ) async {
    final pc = base();
    final ssid = 'Abcdefghij-Abcdefghij-Abcdefghij';
    pc['nets'] = [
      {
        'kind': 'Wi-Fi',
        'ssid': ssid,
        'signal': 86,
        'rx_mbps': 0.1,
        'tx_mbps': 0,
      },
    ];
    await show(tester, pc);
    final t = tester.widget<Text>(find.text(ssid));
    expect(t.maxLines, 1);
    expect(t.overflow, TextOverflow.ellipsis);
  });

  testWidgets('18 letters 1.3', (WidgetTester tester) async {
    final pc = base();
    pc['cpu_temp'] = 97;
    pc['cpu'] = 100;
    await show(tester, pc, scale: 1.3);
    expect(find.text('97 °C warm'), findsOneWidget);
    expect(find.text('12.2 of 61 GB'), findsOneWidget);
    expect(find.text('Down 0.1 · up 0.0 Mbps'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('damaged wrong types', (WidgetTester tester) async {
    final pc = {
      'at': nowS(),
      'cpu': 'abc',
      'cpu_temp': <int>[],
      'cpu_warm': 'x',
      'ram_used_gb': <String, Object?>{},
      'gpus': 'junk',
      'disks': [1, 'two', null],
      'nets': 7,
    };
    await show(tester, pc);
    expect(find.text('This PC'), findsOneWidget);
  });

  testWidgets('damaged wrong field types in lists', (
    WidgetTester tester,
  ) async {
    final pc = base();
    pc['gpus'] = [
      {'name': 5, 'util': 'x', 'temp': true},
    ];
    pc['disks'] = [
      {'size': 9, 'temp': 'hot'},
    ];
    pc['nets'] = [
      {'kind': 3, 'ssid': 4, 'signal': 'x'},
    ];
    await show(tester, pc);
    expect(find.text('This PC'), findsOneWidget);
  });

  testWidgets('damaged at is text', (WidgetTester tester) async {
    final pc = base();
    pc['at'] = 'yesterday';
    await show(tester, pc);
    expect(tester.takeException(), isNull);
    expect(find.textContaining(RegExp(r'^at ')), findsNothing);
    expect(find.text('40%'), findsNothing);
    expect(
      find.text('No fresh status from your computer. It may be off or asleep.'),
      findsOneWidget,
    );
  });

  testWidgets('damaged huge and negative', (WidgetTester tester) async {
    final pc = base();
    pc['cpu'] = 1e12;
    pc['cpu_temp'] = 999999999;
    pc['ram_used_gb'] = 1e15;
    pc['ram_total_gb'] = 0;
    pc['gpus'] = [
      {'util': -50, 'temp': -40},
    ];
    pc['disks'] = [
      {'temp': -40},
    ];
    pc['nets'] = [
      {'signal': 100000, 'rx_mbps': 1e18},
    ];
    await show(tester, pc, scale: 1.3);
    expect(find.text('This PC'), findsOneWidget);
  });

  testWidgets('damaged not a number', (WidgetTester tester) async {
    final pc = base();
    pc['cpu'] = double.nan;
    pc['cpu_temp'] = double.infinity;
    pc['ram_used_gb'] = double.nan;
    pc['ram_total_gb'] = double.infinity;
    await show(tester, pc);
    expect(find.text('This PC'), findsOneWidget);
  });
}
