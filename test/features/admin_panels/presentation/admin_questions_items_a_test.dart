import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/loading.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/presentation/admin_questions_view.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('item 1: progress line while the data has not arrived', (
    tester,
  ) async {
    // mounted without opening the panels: no snapshot yet
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: rig.container,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: AdminQuestionsView()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SisProgressLine), findsOneWidget);
  });

  rig.scene('item 2: no questions', (tester) async {
    rig.load([]);
    await rig.open(tester, size: const Size(412, 2000));
    expect(find.text('No open questions'), findsOneWidget);
  });

  rig.scene('item 3: newest first note and order', (tester) async {
    rig.load([
      rig.q('Q-1', at: 100),
      rig.q('Q-2', at: 300),
      rig.q('Q-3', at: 200),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(find.text('Newest first'), findsOneWidget);

    final q1 = find.text('text Q-1');
    final q2 = find.text('text Q-2');
    final q3 = find.text('text Q-3');

    final dy1 = tester.getTopLeft(q1).dy;
    final dy2 = tester.getTopLeft(q2).dy;
    final dy3 = tester.getTopLeft(q3).dy;

    expect(dy2 < dy3 && dy3 < dy1, isTrue);
  });

  rig.scene('item 4: one card per sub, grouped by topic then sub', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 2),
      rig.q('Q-3', topic: 'tools', sub: '', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(
      find.byKey(const ValueKey('admin-question-group-chat|a')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-group-chat|b')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-group-tools|')),
      findsOneWidget,
    );

    final q2 = find.text('text Q-2');
    final chatBTitle = find
        .byKey(const ValueKey('admin-question-group-chat|b'))
        .first;
    final toolsTitle = find
        .byKey(const ValueKey('admin-question-group-tools|'))
        .first;

    final dyQ2 = tester.getTopLeft(q2).dy;
    final dyChatB = tester.getTopLeft(chatBTitle).dy;
    final dyTools = tester.getTopLeft(toolsTitle).dy;

    expect(dyQ2 > dyChatB && dyQ2 < dyTools, isTrue);
  });

  rig.scene('item 5: header titles', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 2),
      rig.q('Q-3', topic: 'tools', sub: '', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(find.text('Chat · a'), findsOneWidget);
    expect(find.text('Chat · b'), findsOneWidget);
    expect(find.text('Tools'), findsOneWidget);
  });
}
