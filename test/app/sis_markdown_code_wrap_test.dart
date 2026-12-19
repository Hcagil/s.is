// Talk code box text was cut at the right edge on the phone. A fenced code
// block must wrap inside the width, with the continued part indented.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_markdown.dart';

const fence = '\u0060\u0060\u0060';

Future<RenderParagraph> pumpParagraph(
  WidgetTester t,
  String md,
  String needle,
) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 320, child: SisMarkdown(md)),
        ),
      ),
    ),
  );
  await t.pump();
  final f = find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText().contains(needle),
  );
  return t.renderObject<RenderParagraph>(f.first);
}

/// Left edge of the first non-space character of each visual line, top to
/// bottom (leading spaces are part of a line box, so measure the glyph).
List<double> lineLefts(RenderParagraph p) {
  final text = p.text.toPlainText();
  final byTop = <int, double>{};
  for (var i = 0; i < text.length; i++) {
    if (RegExp(r'[\s\u00a0]').hasMatch(text[i])) continue;
    final boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    if (boxes.isEmpty) continue;
    final b = boxes.first;
    final k = b.top.round();
    final cur = byTop[k];
    if (cur == null || b.left < cur) byTop[k] = b.left;
  }
  final keys = byTop.keys.toList()..sort();
  return [for (final k in keys) byTop[k]!];
}

String squash(String s) => s.replaceAll(RegExp(r'[\s\u00a0]'), '');

void main() {
  group('SisMarkdown fenced code box at 320px', () {
    final longLine = ('abcdefghij ' * 12).trim();
    final longMd = '$fence\n$longLine\n$fence';

    testWidgets('long line wraps inside the width', (WidgetTester t) async {
      final p = await pumpParagraph(t, longMd, 'abcdefghij');
      expect(p.size.width, lessThanOrEqualTo(320));
      expect(lineLefts(p).length, greaterThanOrEqualTo(2));
      expect(squash(p.text.toPlainText()), contains(squash(longLine)));
    });

    testWidgets('no sideways scrolling in the code box', (
      WidgetTester t,
    ) async {
      await pumpParagraph(t, longMd, 'abcdefghij');
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        ),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('continued part is indented', (WidgetTester t) async {
      final p = await pumpParagraph(t, longMd, 'abcdefghij');
      final lefts = lineLefts(p);
      expect(lefts.length, greaterThanOrEqualTo(2));
      expect(lefts[1], greaterThan(lefts[0] + 1));
      for (var i = 2; i < lefts.length; i++) {
        expect(lefts[i], closeTo(lefts[1], 0.5));
      }
    });

    testWidgets('unbroken long token also wraps', (WidgetTester t) async {
      final md = '$fence\n${'x' * 150}\n$fence';
      final p = await pumpParagraph(t, md, 'xxxxx');
      expect(p.size.width, lessThanOrEqualTo(320));
      expect(lineLefts(p).length, greaterThanOrEqualTo(2));
      expect(t.takeException(), isNull);
    });

    testWidgets('short lines stay one line each, no indent', (
      WidgetTester t,
    ) async {
      final md = '$fence\nsend 1 photo\ncheck this\nok\n$fence';
      final p = await pumpParagraph(t, md, 'send 1 photo');
      final lefts = lineLefts(p);
      expect(lefts.length, equals(3));
      for (final l in lefts) {
        expect(l, closeTo(lefts[0], 0.5));
      }
    });

    testWidgets('ascii drawing under the width is unchanged', (
      WidgetTester t,
    ) async {
      final md = '$fence\n+------+\n|  hi  |\n+------+\n$fence';
      final p = await pumpParagraph(t, md, '+------+');
      final lefts = lineLefts(p);
      expect(lefts.length, equals(3));
      for (final l in lefts) {
        expect(l, closeTo(lefts[0], 0.5));
      }
    });

    testWidgets('text outside code boxes is unchanged', (WidgetTester t) async {
      final md = '${('word ' * 60).trim()}\n\n$fence\nshort\n$fence';
      final p = await pumpParagraph(t, md, 'word word');
      final lefts = lineLefts(p);
      expect(lefts.length, greaterThanOrEqualTo(2));
      for (final l in lefts) {
        expect(l, closeTo(lefts[0], 0.5));
      }
      expect(p.size.width, lessThanOrEqualTo(320));
    });

    testWidgets('bold outside the code box still renders bold', (
      WidgetTester t,
    ) async {
      final p = await pumpParagraph(t, '**strong** and plain', 'strong');
      TextSpan? found;
      p.text.visitChildren((node) {
        if (node is TextSpan && node.text == 'strong') {
          found = node;
          return false;
        }
        return true;
      });
      expect(found, isNotNull);
      expect(found!.style?.fontWeight, isNotNull);
      expect(
        found!.style!.fontWeight!.value,
        greaterThanOrEqualTo(FontWeight.w600.value),
      );
    });
  });
}
