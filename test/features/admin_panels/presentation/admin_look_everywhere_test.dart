import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart' show k;
import '../../../support/page_walk.dart' show loadAppFonts;
import 'admin_look_cards_tasks_test.dart' show data;

double size(WidgetTester t, Finder f) =>
    DefaultTextStyle.of(t.element(f)).style
        .merge(t.widget<Text>(f).style)
        .fontSize!;

void main() {
  setUpAll(loadAppFonts);
  final rig = QRig();
  setUp(rig.setUp);
  const phone = Size(412, 900);

  rig.scene('look 37: Link this phone is a smaller heading', (t) async {
    rig.repo.statusResult = const Ok(
      AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
    );
    rig.rebuild();
    await rig.open(t, size: phone, locked: true);
    final heading = size(t, find.text('Link this phone'));
    expect(heading, lessThan(size(t, find.text('Admin Panels'))));
    expect(
      heading,
      greaterThan(
        size(t, find.text('You can link this phone only at your computer.')),
      ),
      reason: 'still a heading',
    );
  });

  rig.scene(
    'look 55: the red number sits on the corner of the picture, the names have one size',
    (t) async {
      rig.load([rig.q('Q-1', at: 2), ...data()]);
      await rig.open(t, size: phone);
      final item = k('admin-bar-2');
      final picture = t.getRect(
        find.descendant(of: item, matching: find.byType(Icon)),
      );
      final red = find.descendant(
        of: item,
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && w.decoration is ShapeDecoration,
        ),
      );
      expect(red, findsOneWidget);
      final c =
          (t.widget<DecoratedBox>(red).decoration as ShapeDecoration).color!;
      expect(c.r > 2 * c.g && c.r > 2 * c.b, isTrue, reason: 'red');
      expect(
        t.getRect(red).contains(picture.topRight),
        isTrue,
        reason: 'on the corner',
      );
      expect(
        t.getRect(red).contains(picture.center),
        isFalse,
        reason: 'not over the picture',
      );
      final names = {
        for (final name in ['Dashboard', 'Talk', 'Questions', 'Tasks', 'Cards'])
          size(
            t,
            find.descendant(
              of: k('admin-bottom-bar'),
              matching: find.text(name),
            ),
          ),
      };
      expect(names, hasLength(1));
    },
  );

  for (final b in Brightness.values) {
    rig.scene(
      'look 50: copper and rounded cards, the phone is set to ${b.name}',
      (t) async {
        rig.brightness = b;
        rig.load(data());
        await rig.open(t, size: phone);
        await rig.tapTab(t, 'Tasks');
        final theme = Theme.of(t.element(k('admin-tasks-from-M')));
        expect(theme.brightness, b);
        final c = theme.colorScheme.primary;
        expect(c.r > c.g && c.g > c.b, isTrue, reason: 'copper');
        final card = t.widget<Material>(
          find
              .ancestor(
                of: k('admin-tasks-from-M'),
                matching: find.byWidgetPredicate(
                  (w) => w is Material && w.shape is RoundedRectangleBorder,
                ),
              )
              .first,
        );
        expect(
          ((card.shape! as RoundedRectangleBorder).borderRadius as BorderRadius)
              .topLeft
              .x,
          greaterThan(0),
        );
        expect(
          card.color!.computeLuminance() > 0.5,
          b == Brightness.light,
          reason: 'the card is ${b.name}',
        );
      },
    );
  }
}
