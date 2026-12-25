import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(rig.setUp);
  void scene(String name, Future<void> Function(WidgetTester) body) =>
      rig.scene(name, (tester) async {
        await body(tester);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      });
  AdminItem task(String id, String name) => AdminItem(
        id: 't:$id',
        kind: 'task',
        seq: 1,
        removed: false,
        fields: {
          'id': id,
          'name': name,
          'change': 'change of $name',
        },
      );
  List<Map<String, Object?>> sent() =>
      rig.repo.sent.where((m) => m['kind'] != 'resync').toList();
  Future<void> openRow(WidgetTester t) async {
    await t.tap(find.text('first task'));
    await t.pumpAndSettle();
  }

  Future<void> begin(WidgetTester t) async {
    rig.load([
      task('T-M-001', 'first task'),
      task('T-M-002', 'second task'),
    ]);
    await rig.open(t, size: size);
    await rig.tapTab(t, 'Tasks');
    await openRow(t);
  }

  for (final what in ['go', 'discard']) {
    final button = find.byKey(ValueKey('admin-task-$what-T-M-001'));
    scene('$what: two quick taps send one message', (tester) async {
      await begin(tester);
      rig.repo.slowSend = Completer<void>();
      await tester.tap(button);
      await tester.pump();
      if (tester.any(button)) await tester.tap(button, warnIfMissed: false);
      await tester.pump(const Duration(seconds: 1));
      expect(sent().length, 1);
      expect(sent().single['id'], 'T-M-001');
      expect(sent().single['decision'], what);
      rig.repo.slowSend!.complete();
      await tester.pumpAndSettle();
    });
    scene('$what: after ok the task is gone and the other stays', (
      tester,
    ) async {
      await begin(tester);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final a = rig.container.read(adminPanelsProvider).answers.last;
      await rig.deliver(tester, [okResult(a.epoch, a.upSeq)]);
      expect(find.text('first task'), findsNothing);
      expect(find.text('second task'), findsOneWidget);
      expect(find.text('Your go 1'), findsOneWidget);
      expect(sent().length, 1);
    });
    scene('$what: a refused decision comes back and can be sent again', (
      tester,
    ) async {
      await begin(tester);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final a = rig.container.read(adminPanelsProvider).answers.last;
      await rig.deliver(tester, [
        failResult(a.epoch, a.upSeq, AdminAnswerCode.unknownItem),
      ]);
      expect(find.text('first task'), findsOneWidget);
      if (!tester.any(button)) await openRow(tester);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(sent().length, 2);
    });
  }
}
