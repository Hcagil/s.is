import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_versions_rig.dart';
import '../application/admin_file_fakes.dart';

Future<MockVersionsRig> send(WidgetTester t, String caption) async {
  final h = MockVersionsRig();
  await h.start(t, 17, 0, 30);
  final m = h.version(1);
  final f = m['fields']! as Map<String, Object?>;
  f['text'] = 'Here is the plan';
  f['file'] = {
    ...testPointer(
      path: '11111111-2222-4333-8444-555555555555/${'a' * 32}',
      name: 'plan.pdf',
      mime: 'application/pdf',
      conv: 'c1',
      exp: dec(16, 17, 46).millisecondsSinceEpoch ~/ 1000 + 604800,
    ).toJson(),
    'kind': 'file',
    'v': 1,
    'media': 'file',
    'caption': caption,
  };
  await h.computer(t, [h.words(1, 17, 0), m, h.words(3, 18, 0)]);
  return h;
}

Finder words(String s) => find.textContaining(s, findRichText: true);

void main() {
  testWidgets(
    'different words in the message and the caption both stand, once each',
    (WidgetTester t) async {
      final h = await send(t, 'Second thoughts');
      expect(words('Here is the plan'), findsOneWidget);
      expect(words('Second thoughts'), findsOneWidget);
      await h.close(t);
    },
  );

  testWidgets('a caption that differs only by blanks at its ends stands once', (
    WidgetTester t,
  ) async {
    final h = await send(t, '  Here is the plan \n');
    expect(words('Here is the plan'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('admin-file-bubble-m:m-2')),
      findsOneWidget,
    );
    await h.close(t);
  });

  testWidgets('a caption that only starts like the message stays', (
    WidgetTester t,
  ) async {
    final h = await send(t, 'Here is the plan, part two');
    expect(words('Here is the plan'), findsNWidgets(2));
    expect(words('part two'), findsOneWidget);
    await h.close(t);
  });

  testWidgets(
    'a file the phone stored at the wrong time stands at its message',
    (WidgetTester t) async {
      final h = MockVersionsRig();
      await h.start(
        t,
        17,
        9,
        0,
        kept: [
          {
            'id': 'm:m-2',
            'dir': 'down',
            'name': 'plan.pdf',
            'size': 100,
            'state': 'ready',
            'at': dec(17, 0, 30).millisecondsSinceEpoch,
            'conv': 'c1',
            'path': '/tmp/in/a.zip',
            'seq': 3,
          },
        ],
      );
      final m = h.version(1, file: false);
      (m['fields']! as Map<String, Object?>)['text'] = 'Here is the plan';
      await h.computer(t, [h.words(1, 17, 0), m, h.words(3, 18, 0)]);
      final card = find.byKey(const ValueKey('admin-file-bubble-m:m-2'));
      expect(card, findsOneWidget);
      expect(
        t.getTopLeft(card).dy,
        greaterThan(t.getTopLeft(find.text('words 1')).dy),
      );
      expect(
        t.getTopLeft(card).dy,
        lessThan(t.getTopLeft(find.text('words 3')).dy),
      );
      expect(find.text('00:30'), findsNothing);
      expect(find.byKey(const ValueKey('admin-day-2026-12-17')), findsNothing);
      await h.close(t);
    },
  );
}
