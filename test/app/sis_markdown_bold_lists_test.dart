import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_markdown.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../support/fakes.dart';

Future<void> pump(
  WidgetTester tester,
  String text, {
  bool selectable = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [linkOpenerProvider.overrideWithValue(LinkOpenerFake())],
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SisMarkdown(text, selectable: selectable),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

String allText(WidgetTester tester) {
  final richTexts = tester.widgetList<RichText>(find.byType(RichText));
  final selectableTexts = tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  );
  final a = richTexts.map((w) => w.text.toPlainText()).join('\n');
  final b = selectableTexts
      .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
      .join('\n');
  return '$a\n$b';
}

void _collectBold(InlineSpan span, FontWeight? inherited, StringBuffer out) {
  if (span is! TextSpan) return;
  final w = span.style?.fontWeight ?? inherited;
  final isBold = w != null && w.value >= FontWeight.w600.value;
  if (isBold && span.text != null) out.write(span.text);
  for (final c in span.children ?? const <InlineSpan>[]) {
    _collectBold(c, w, out);
  }
}

String boldText(WidgetTester tester) {
  final out = StringBuffer();
  for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
    _collectBold(r.text, null, out);
    out.write('\n');
  }
  for (final s in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    final t = s.textSpan;
    if (t != null) _collectBold(t, null, out);
    out.write('\n');
  }
  return out.toString();
}

const para = "You're right: a file in the app is easier to share.";
const l1 =
    "1. **A Share button (my recommendation):** Android's own menu. From there you pick the app.";
const l2 = "2. **A Save button:** puts the file in Downloads.";
const l3 = "3. **Both buttons.**";
const l4 = "4. **Something else:** write what you meant.";
const b1 = "- **Merged:** text";

void main() {
  testWidgets('numbered line 1: bold with parentheses and colon', (
    tester,
  ) async {
    await pump(tester, l1);
    expect(allText(tester), isNot(contains('**')));
    expect(boldText(tester), contains('A Share button (my recommendation):'));
    expect(allText(tester), contains("Android's own menu."));
  });

  testWidgets('numbered line 2: bold with colon', (tester) async {
    await pump(tester, l2);
    expect(allText(tester), isNot(contains('**')));
    expect(boldText(tester), contains('A Save button:'));
    expect(allText(tester), contains('puts the file in Downloads.'));
  });

  testWidgets('numbered line 3: bold ending with period', (tester) async {
    await pump(tester, l3);
    expect(allText(tester), isNot(contains('**')));
    expect(boldText(tester), contains('Both buttons.'));
  });

  testWidgets('numbered line 4: bold with colon and rest', (tester) async {
    await pump(tester, l4);
    expect(allText(tester), isNot(contains('**')));
    expect(boldText(tester), contains('Something else:'));
    expect(allText(tester), contains('write what you meant.'));
  });

  testWidgets('bullet line 1: bold with colon', (tester) async {
    await pump(tester, b1);
    expect(allText(tester), isNot(contains('**')));
    expect(boldText(tester), contains('Merged:'));
    expect(allText(tester), contains('text'));
  });

  testWidgets('whole message with blank line after paragraph', (tester) async {
    final text = [para, '', l1, l2, l3, l4].join('\n');
    await pump(tester, text);
    expect(allText(tester), isNot(contains('**')));
    final bold = boldText(tester);
    expect(bold, contains('A Share button (my recommendation):'));
    expect(bold, contains('A Save button:'));
    expect(bold, contains('Both buttons.'));
    expect(bold, contains('Something else:'));
  });

  testWidgets('whole message without blank line after paragraph', (
    tester,
  ) async {
    final text = [para, l1, l2, l3, l4].join('\n');
    await pump(tester, text);
    expect(allText(tester), isNot(contains('**')));
    final bold = boldText(tester);
    expect(bold, contains('A Share button (my recommendation):'));
    expect(bold, contains('A Save button:'));
    expect(bold, contains('Both buttons.'));
    expect(bold, contains('Something else:'));
  });

  testWidgets('whole message selectable', (tester) async {
    final text = [para, '', l1, l2, l3, l4].join('\n');
    await pump(tester, text, selectable: true);
    expect(allText(tester), isNot(contains('**')));
    final bold = boldText(tester);
    expect(bold, contains('A Share button (my recommendation):'));
    expect(bold, contains('A Save button:'));
    expect(bold, contains('Both buttons.'));
    expect(bold, contains('Something else:'));
  });

  testWidgets('bullet list of two bold lines', (tester) async {
    final text = [b1, '- **Kept:** other'].join('\n');
    await pump(tester, text);
    expect(allText(tester), isNot(contains('**')));
    final bold = boldText(tester);
    expect(bold, contains('Merged:'));
    expect(bold, contains('Kept:'));
  });

  test('shieldGlobs keeps bold pairs in list lines', () {
    for (final line in [l1, l2, l3, l4, b1]) {
      expect(shieldGlobs(line), line);
    }
  });

  testWidgets('paragraph bold ending with period at line end', (tester) async {
    await pump(tester, 'Pick **Both buttons.**');
    expect(allText(tester), isNot(contains('**')));
    expect(boldText(tester), contains('Both buttons.'));
  });
}
