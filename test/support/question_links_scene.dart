import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'question_links_rig.dart';

/// How strongly the message or file [id] is lit now: 0 is not at all.
double lightOf(WidgetTester t, String id) {
  final boxes = t.widgetList<DecoratedBox>(
    find.descendant(
      of: byK('admin-anchor-$id'),
      matching: find.byType(DecoratedBox),
      matchRoot: true,
    ),
  );
  final decoration = boxes.first.decoration;
  if (decoration is! BoxDecoration) return 0;
  final color = decoration.color;
  return color == null ? 0 : color.a;
}

/// One test on [rig]: unmounts and disposes at the end. Without [semantics]
/// the tree for screen readers is not built.
void linksScene(
  LinksRig rig,
  String name,
  Future<void> Function(WidgetTester) body, {
  bool semantics = true,
}) {
  testWidgets(name, semanticsEnabled: semantics, (t) async {
    addTearDown(() {
      if (t.binding.lifecycleState == AppLifecycleState.paused) {
        rig.q.toForeground(t);
      }
    });
    await body(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    rig.q.container.dispose();
  });
}
