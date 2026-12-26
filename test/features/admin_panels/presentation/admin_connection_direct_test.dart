import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/admin_two_road_rig.dart';
import '../application/admin_fakes.dart';

void main() {
  testWidgets('green on the direct road, blue on the cloud road', (
    tester,
  ) async {
    final rig = TwoRoadRig();
    rig.start();

    rig.cloud.rows.add(snapRow(1, 1, cursor: 5, items: []));
    rig.direct.rows.add(snapRow(1, 1, cursor: 5, items: []));

    rig.rail.next = AdminRail.direct;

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

    void only(String s) {
      for (final k in ['direct', 'cloud', 'connecting', 'offline']) {
        expect(
          find.byKey(ValueKey('admin-conn-$k')),
          k == s ? findsOneWidget : findsNothing,
          reason: 'icon $k',
        );
      }
    }

    only('direct');

    final colour = tester
        .widget<Icon>(
          find.descendant(
            of: find.byKey(const ValueKey('admin-conn-direct')),
            matching: find.byType(Icon),
            matchRoot: true,
          ),
        )
        .color!;
    expect(HSVColor.fromColor(colour).hue, inInclusiveRange(90, 160));

    rig.rail.next = AdminRail.cloud;
    await tester.pump(adminPollEvery);
    await tester.pump();
    await tester.pump();

    only('cloud');

    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  });
}
