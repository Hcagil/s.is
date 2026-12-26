import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/admin_two_road_rig.dart';
import '../application/admin_fakes.dart';

const adminPollEvery = Duration(seconds: 5);

Future<void> advance(WidgetTester t, TwoRoadRig rig, int s) async {
  for (var i = 0; i < s; i++) {
    rig.now = rig.now.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
  }
}

Future<void> start(
  WidgetTester t,
  TwoRoadRig rig, {
  AdminRail road = AdminRail.cloud,
  int? age,
}) async {
  rig.start();
  rig.rail.next = road;
  rig.rail.computerAgeSec = age;
  final row = snapRow(1, 1, cursor: 5, items: []);
  rig.cloud.rows.add(row);
  rig.direct.rows.add(row);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: rig.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const AdminPanelsScreen(),
      ),
    ),
  );
  await t.pump();
  await t.pump();
}

void only(String s, WidgetTester tester) {
  for (final k in ['direct', 'cloud', 'connecting', 'offline']) {
    expect(
      find.byKey(ValueKey('admin-conn-$k')),
      k == s ? findsOneWidget : findsNothing,
      reason: 'icon $k',
    );
  }
}

void main() {
  testWidgets('a tap ends the direct door rest', (tester) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.direct, age: 91);
    final before = rig.rail.endRests;
    await tester.tap(find.byKey(const ValueKey('admin-conn-offline')));
    await tester.pump();
    await tester.pump();
    expect(rig.rail.endRests, before + 1);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets('direct age 90 is green', (tester) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.direct, age: 90);
    only('direct', tester);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets('direct age 91 is red at once', (tester) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.direct, age: 91);
    only('offline', tester);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets('direct age unknown is green', (tester) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.direct, age: null);
    only('direct', tester);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets('blue turns green only after two direct reads in a row', (
    tester,
  ) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.cloud);
    only('cloud', tester);
    rig.rail.next = AdminRail.direct;
    await advance(tester, rig, 5);
    only('cloud', tester);
    await advance(tester, rig, 5);
    only('direct', tester);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets('green turns blue at once', (tester) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.direct);
    only('direct', tester);
    rig.rail.next = AdminRail.cloud;
    await advance(tester, rig, 5);
    only('cloud', tester);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets('a read that runs after a good status never turns red', (
    tester,
  ) async {
    final rig = TwoRoadRig();
    await start(tester, rig, road: AdminRail.cloud);
    rig.cloud.parkNextFetch();
    await advance(tester, rig, 60);
    expect(find.byKey(const ValueKey('admin-conn-offline')), findsNothing);
    rig.cloud.release();
    await advance(tester, rig, 1);
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });

  testWidgets(
    'old age over direct, then direct silent and the cloud has the same data: red; newer Dashboard: blue',
    (tester) async {
      final rig = TwoRoadRig();
      rig.start();
      final dashboard = AdminItem(
        id: 'dashboard',
        kind: 'dashboard',
        seq: 1,
        removed: false,
        fields: {
          'working': [],
          'sessions': [],
          'at': rig.now.millisecondsSinceEpoch ~/ 1000,
        },
      );
      final row = snapRow(1, 1, cursor: 5, items: [dashboard]);
      rig.cloud.rows.add(row);
      rig.direct.rows.add(row);
      rig.rail.next = AdminRail.direct;
      rig.rail.computerAgeSec = 91;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: rig.container,
          child: MaterialApp(
            theme: sisTheme(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AdminPanelsScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      only('offline', tester);
      rig.rail.next = AdminRail.cloud;
      await advance(tester, rig, 5);
      only('offline', tester);
      await advance(tester, rig, 10);
      only('offline', tester);
      final newDashboard = AdminItem(
        id: 'dashboard',
        kind: 'dashboard',
        seq: 2,
        removed: false,
        fields: {
          'working': [],
          'sessions': [],
          'at': rig.now.millisecondsSinceEpoch ~/ 1000,
        },
      );
      rig.cloud.rows.add(
        snapRow(6, 2, snapId: 's2', cursor: 6, items: [newDashboard]),
      );
      await advance(tester, rig, 6);
      only('cloud', tester);
      await tester.pumpWidget(const SizedBox());
      rig.dispose();
    },
  );
}
