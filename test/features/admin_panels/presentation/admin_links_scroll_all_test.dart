import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_reading.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

void main() {
  final r = LinksRig();
  setUp(r.setUp);
  final p = LinksReading(r);

  int n(String id) => int.parse(id.substring(1));

  Future<void> read(
    WidgetTester t,
    double dy,
    String end,
    Set<String> seen,
  ) async {
    for (var i = 0; i < 400 && !p.wholly(t, end); i++) {
      final before = {for (final (id, y) in p.shown(t)) id: y};
      await p.drag(t, dy);
      final after = p.shown(t);
      for (var k = 1; k < after.length; k++) {
        expect(n(after[k].$1), n(after[k - 1].$1) + 1, reason: 'neighbours');
      }
      final moves = [
        for (final (id, y) in after)
          if (before.containsKey(id)) y - before[id]!,
      ];
      expect(moves, isNotEmpty, reason: 'no message is jumped over');
      for (final m in moves) {
        expect(m, closeTo(moves.first, 1));
        expect(m * dy.sign, inInclusiveRange(-0.5, dy.abs() + 0.5));
      }
      seen.addAll(after.map((e) => e.$1));
    }
    expect(p.wholly(t, end), isTrue, reason: 'message $end is reached');
  }

  linksScene(
    r,
    'opened from a question in the middle of 1000 messages: scrolling up reaches the first, scrolling down the last, none twice, none missing, no jump',
    semantics: false,
    (t) async {
      p.load(p.messages(1000, at: 500, from: 0));
      await p.fromQuestion(t);
      final seen = p.ids(t).toSet();
      await read(t, 400, 'm0', seen);
      expect(p.ids(t).first, 'm0');
      final y = p.topOf(t, 'm0');
      await p.drag(t, 400);
      expect(
        p.topOf(t, 'm0'),
        closeTo(y!, 0.5),
        reason: 'nothing above the first',
      );
      await read(t, -400, 'm999', seen);
      expect(p.ids(t).last, 'm999');
      final z = p.topOf(t, 'm999');
      await p.drag(t, -400);
      expect(p.topOf(t, 'm999'), closeTo(z!, 0.5));
      expect(seen, {for (var i = 0; i < 1000; i++) 'm$i'});
    },
  );

  linksScene(
    r,
    'older messages that arrive while I scroll up do not move what I read, and all of them can be reached',
    semantics: false,
    (t) async {
      p.load(p.messages(300, at: 250, from: 200));
      await p.fromQuestion(t);
      final seen = p.ids(t).toSet();
      await p.drag(t, 300);
      seen.addAll(p.ids(t));
      final before = p.shown(t);
      await r.change(t, items: p.messages(200, at: 250));
      final after = p.shown(t);
      expect(after.map((e) => e.$1), before.map((e) => e.$1));
      for (var i = 0; i < after.length; i++) {
        expect(after[i].$2, closeTo(before[i].$2, 0.5));
      }
      await read(t, 400, 'm0', seen);
      await read(t, -400, 'm299', seen);
      expect(seen, {for (var i = 0; i < 300; i++) 'm$i'});
    },
  );

  linksScene(
    r,
    'older messages that arrive while I am at the first message do not move it',
    semantics: false,
    (t) async {
      p.load(p.messages(300, at: 250, from: 200));
      await p.fromQuestion(t);
      await read(t, 400, 'm200', <String>{});
      final y = p.topOf(t, 'm200')!;
      await r.change(t, items: p.messages(200, at: 250));
      expect(p.topOf(t, 'm200'), closeTo(y, 0.5));
      await p.drag(t, 300);
      expect(p.ids(t), contains('m199'));
    },
  );
}
