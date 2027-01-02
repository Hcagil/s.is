import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart' show loadAppFonts;
import '../../../support/question_links_rig.dart' show says;
import 'admin_page_walk_test.dart' show rig, tab, key;
import 'admin_under_glass_test.dart' show conv;

// Bar labels are not small notes: they belong to the bar.
Iterable<Element> pageTexts() {
  final inBar = find
      .descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.byType(RichText),
      )
      .evaluate()
      .toSet();
  return find.byType(RichText).evaluate().where((e) => !inBar.contains(e));
}

void main() {
  setUpAll(loadAppFonts);
  setUp(rig.setUp);

  for (final dark in [false, true]) {
    rig.scene(
      'glass header: the small lines have the main text colour, ${dark ? 'dark' : 'light'}',
      (t) async {
        // Helper to get the actual color painted by a RenderParagraph.
        Color colorOf(Element e) {
          final p = e.renderObject as RenderParagraph;
          final s = p.text.style!;
          Color? last;
          p.text.visitChildren((span) {
            if (span is TextSpan && span.text?.isNotEmpty == true) {
              if (span.style?.color != null) {
                last = span.style!.color;
              }
            }
            return true;
          });
          return last ?? s.color!;
        }

        // Helper to get the font size painted by a RenderParagraph.
        double sizeOf(Element e) {
          final p = e.renderObject as RenderParagraph;
          final s = p.text.style!;
          double? last;
          p.text.visitChildren((span) {
            if (span is TextSpan && span.text?.isNotEmpty == true) {
              if (span.style?.fontSize != null) {
                last = span.style!.fontSize;
              }
            }
            return true;
          });
          return last ?? s.fontSize!;
        }

        rig.brightness = dark ? Brightness.dark : Brightness.light;
        rig.load([
          conv({'hist_at': 1, 'full': false}),
          for (var i = 0; i < 3; i++)
            says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
        ]);
        await rig.open(t, size: const Size(360, 640));
        await tab(t, 'Talk');

        // Collect all size-13 RichText colors on the screen (outside header).
        final listNotes = [
          for (final e in pageTexts())
            if (sizeOf(e) == 13) colorOf(e).toARGB32(),
        ];
        expect(listNotes, isNotEmpty);

        await key(t, 'admin-conv-tile-c1');

        // Find the header BackdropFilter.
        final header = find
            .ancestor(
              of: find.byKey(const ValueKey('admin-talk-back')),
              matching: find.byType(BackdropFilter),
            )
            .first;

        // Small lines inside header.
        final small = find
            .descendant(of: header, matching: find.byType(RichText))
            .evaluate()
            .where((e) => sizeOf(e) == 13)
            .toList();
        expect(small, isNotEmpty);
        expect(
          find.descendant(
            of: header,
            matching: find.byKey(const ValueKey('admin-talk-older-missing')),
          ),
          findsOneWidget,
        );

        // Main text color from theme.
        final main = Theme.of(
          t.element(find.byKey(const ValueKey('admin-talk-back'))),
        ).colorScheme.onSurface;

        // Verify small lines inside header use main color.
        for (final e in small) {
          expect(
            colorOf(e).toARGB32(),
            main.toARGB32(),
            reason: (e.renderObject as RenderParagraph).text.toPlainText(),
          );
        }

        // Verify small notes elsewhere stay grey.
        expect(listNotes, everyElement(isNot(main.toARGB32())));
        for (final e in pageTexts()) {
          if (sizeOf(e) == 13 && !small.contains(e)) {
            expect(
              colorOf(e).toARGB32(),
              isNot(main.toARGB32()),
              reason: (e.renderObject as RenderParagraph).text.toPlainText(),
            );
          }
        }
      },
    );
  }
}
