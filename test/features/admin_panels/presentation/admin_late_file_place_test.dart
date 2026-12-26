import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_versions_rig.dart';
import '../application/admin_file_fakes.dart';

void main() {
  const kinds = [
    ('pdf', 'application/pdf', 'file', 'plan.pdf'),
    ('photo', 'image/png', 'image', 'shot.png'),
  ];

  for (final (kind, mime, media, name) in kinds) {
    testWidgets('$kind heard of late stands at its message', (
      WidgetTester t,
    ) async {
      final h = MockVersionsRig();
      await h.start(t, 17, 0, 30);
      final m = h.version(1);
      final f = m['fields']! as Map<String, Object?>;
      f['text'] = 'Here is the plan';
      f['file'] = {
        ...testPointer(
          path: '11111111-2222-4333-8444-555555555555/${'a' * 32}',
          name: name,
          mime: mime,
          conv: 'c1',
          exp: dec(16, 17, 46).millisecondsSinceEpoch ~/ 1000 + 604800,
        ).toJson(),
        'kind': 'file',
        'v': 1,
        'media': media,
        'caption': 'Here is the plan',
        if (media == 'image') 'w': 80,
        if (media == 'image') 'h': 40,
      };
      await h.computer(t, [h.words(1, 17, 0), m, h.words(3, 18, 0)]);

      final card = find.byKey(const ValueKey('admin-file-bubble-m:m-2'));
      expect(card, findsOneWidget);

      double y(WidgetTester tester, Finder finder) =>
          tester.getTopLeft(finder).dy;

      expect(y(t, card), greaterThan(y(t, find.text('words 1'))));
      expect(y(t, card), lessThan(y(t, find.text('words 3'))));
      expect(find.text('00:30'), findsNothing);
      expect(find.text('17:46'), findsWidgets);
      expect(find.byKey(const ValueKey('admin-day-2026-12-17')), findsNothing);

      await h.close(t);
    });

    testWidgets('$kind: the same words stand once', (WidgetTester t) async {
      final h = MockVersionsRig();
      await h.start(t, 17, 0, 30);
      final m = h.version(1);
      final f = m['fields']! as Map<String, Object?>;
      f['text'] = 'Here is the plan';
      f['file'] = {
        ...testPointer(
          path: '11111111-2222-4333-8444-555555555555/${'a' * 32}',
          name: name,
          mime: mime,
          conv: 'c1',
          exp: dec(16, 17, 46).millisecondsSinceEpoch ~/ 1000 + 604800,
        ).toJson(),
        'kind': 'file',
        'v': 1,
        'media': media,
        'caption': 'Here is the plan',
        if (media == 'image') 'w': 80,
        if (media == 'image') 'h': 40,
      };
      await h.computer(t, [h.words(1, 17, 0), m, h.words(3, 18, 0)]);

      expect(
        find.textContaining('Here is the plan', findRichText: true),
        findsOneWidget,
      );

      await h.close(t);
    });
  }
}
