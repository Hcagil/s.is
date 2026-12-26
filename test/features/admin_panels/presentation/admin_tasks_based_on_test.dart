import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(rig.setUp);
  AdminItem task(String id, String name, Object? basis) => AdminItem(
    id: 't:$id',
    kind: 'task',
    seq: 1,
    removed: false,
    fields: {
      'id': id,
      'name': name,
      'change': 'change of $name',
      'basis': ?basis,
    },
  );
  final based = find.textContaining('Based on', findRichText: true);

  rig.scene('a string basis shows only in the opened row', (tester) async {
    rig.load([
      task('T-M-1', 'alpha', 'owner said so'),
      task('T-M-2', 'beta', null),
    ]);
    await rig.open(tester, size: size);
    await rig.tapTab(tester, 'Tasks');

    expect(based, findsNothing);

    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Based on: owner said so', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();
    expect(based, findsNothing);
  });

  rig.scene('a list basis is joined with a comma', (tester) async {
    rig.load([
      task('T-M-1', 'alpha', ['card one', 'card two']),
      task('T-M-2', 'beta', null),
    ]);
    await rig.open(tester, size: size);
    await rig.tapTab(tester, 'Tasks');

    await tester.tap(find.text('alpha'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Based on: card one, card two', findRichText: true),
      findsOneWidget,
    );
  });

  for (final v in <Object?>[null, '', <String>[]]) {
    rig.scene('no line for basis $v', (tester) async {
      rig.load([task('T-M-1', 'alpha', 'x'), task('T-M-2', 'beta', v)]);
      await rig.open(tester, size: size);
      await rig.tapTab(tester, 'Tasks');

      await tester.tap(find.text('alpha'));
      await tester.pumpAndSettle();
      expect(based, findsOneWidget);

      await tester.tap(find.text('beta'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('change of beta', findRichText: true),
        findsOneWidget,
      );
      expect(based, findsNothing);
    });
  }
}
