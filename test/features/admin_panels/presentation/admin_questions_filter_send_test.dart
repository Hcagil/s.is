import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(rig.setUp);

  // helper: a question of group 'urgent' | 'job' | 'norush'
  AdminItem inGroup(AdminItem i, String group) => AdminItem(
        id: i.id,
        kind: i.kind,
        seq: i.seq,
        removed: i.removed,
        fields: {...i.fields, 'group': group},
      );
  List<AdminItem> items() => [
        inGroup(rig.q('Q-1', topic: 'chat', sub: 's1', at: 3), 'urgent'),
        inGroup(rig.q('Q-2', topic: 'chat', sub: 's1', at: 2), 'job'),
      ];
  // both questions are in the SAME topic card 'chat|s1'
  List<Object?> answersSent() =>
      [for (final m in rig.repo.sent) if (m.containsKey('answer')) '${m['id']}=${m['answer']}'];
  Future<void> chip(WidgetTester t, String g) async {
    await t.tap(find.byKey(ValueKey('admin-questions-filter-$g')));
    await t.pumpAndSettle();
  }

  rig.scene('an unsent answer stays under its filter', (tester) async {
    rig.load(items());
    await rig.open(tester, size: size);
    // answer Q-1 with 'b' under urgent
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'b');
    await rig.tapBack(tester);

    // switch to job filter
    await chip(tester, 'job');
    expect(find.text('text Q-2'), findsOneWidget);
    expect(find.text('text Q-1'), findsNothing);
    expect(find.byKey(ValueKey('admin-question-not-sent-Q-1')), findsNothing);
    expect(find.byKey(ValueKey('admin-draft-mark')), findsOneWidget);

    // back to urgent filter
    await chip(tester, 'urgent');
    expect(find.byKey(ValueKey('admin-question-not-sent-Q-1')), findsOneWidget);
    expect(find.text('b'), findsOneWidget);
    expect(answersSent(), isEmpty);
  });

  rig.scene('Send under a filter sends only that group', (tester) async {
    rig.load(items());
    await rig.open(tester, size: size);
    // answer Q-1 with 'b' under urgent
    await rig.openRow(tester, 'Q-1');
    await rig.pick(tester, 'b');
    await rig.tapBack(tester);

    // switch to job filter and answer Q-2
    await chip(tester, 'job');
    await rig.openRow(tester, 'Q-2');
    await rig.pick(tester, 'a');
    await rig.tapBack(tester);

    // send under job filter
    await tester.tap(find.byKey(ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
    expect(answersSent(), ['Q-2=a']);

    // back to urgent filter
    await chip(tester, 'urgent');
    expect(find.byKey(ValueKey('admin-question-not-sent-Q-1')), findsOneWidget);
    expect(find.text('b'), findsOneWidget);

    // send again under urgent filter
    await tester.tap(find.byKey(ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
    expect(answersSent(), ['Q-2=a', 'Q-1=b']);
  });
}
