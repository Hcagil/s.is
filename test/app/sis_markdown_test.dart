import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_markdown.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../support/fakes.dart';

/// Helper to tap a span with the given [text] inside a [RichText].
Future<void> tapSpan(WidgetTester tester, String text) async {
  final richText = tester.widget<RichText>(
    find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains(text),
    ),
  );
  TapGestureRecognizer? recognizer;
  richText.text.visitChildren((InlineSpan span) {
    if (span is TextSpan && span.text == text) {
      recognizer = span.recognizer as TapGestureRecognizer?;
      return false;
    }
    return true;
  });
  if (recognizer != null && recognizer!.onTap != null) {
    recognizer!.onTap!();
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<void> pump(
  WidgetTester tester,
  String text, {
  bool selectable = false,
  LinkOpenerFake? opener,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        linkOpenerProvider.overrideWithValue(opener ?? LinkOpenerFake()),
      ],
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
  final richTextStrings = richTexts.map((w) => w.text.toPlainText()).join('\n');
  final selectableStrings = selectableTexts
      .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
      .join('\n');
  return '$richTextStrings\n$selectableStrings';
}

void main() {
  testWidgets('bold and code render without raw markers', (tester) async {
    await pump(tester, '**bold** and `code` here');
    final text = allText(tester);
    expect(text, contains('bold'));
    expect(text, contains('code'));
    expect(text, isNot(contains('**')));
    expect(text, isNot(contains('`')));
  });

  testWidgets('list renders items without raw markers', (tester) async {
    await pump(tester, '- one\n- two');
    final text = allText(tester);
    expect(text, contains('one'));
    expect(text, contains('two'));
    expect(text, isNot(contains('- one')));
  });

  testWidgets('GFM table renders cells', (tester) async {
    await pump(tester, '| a | b |\n|---|---|\n| c | d |');
    final text = allText(tester);
    expect(text, contains('a'));
    expect(text, contains('b'));
    expect(text, contains('c'));
    expect(text, contains('d'));
    expect(text, isNot(contains('|')));
    expect(text, isNot(contains('---')));
  });

  test('shieldGlobs wraps globs outside code', () {
    expect(shieldGlobs('see *.md now'), 'see `*.md` now');
    expect(shieldGlobs('in lib/** ok'), 'in `lib/**` ok');
    expect(shieldGlobs('a **/x b'), 'a `**/x` b');
  });

  test('shieldGlobs leaves inline code unchanged', () {
    expect(shieldGlobs('already `*.md` here'), 'already `*.md` here');
  });

  test('shieldGlobs leaves normal bold alone', () {
    expect(shieldGlobs('**bold** text'), '**bold** text');
  });

  testWidgets('glob renders literally not as bold', (tester) async {
    await pump(tester, 'files *.md and lib/** here');
    final text = allText(tester);
    expect(text, contains('*.md'));
    expect(text, contains('lib/**'));
  });

  test('isSafeMarkdownLink allows http and https only', () {
    expect(isSafeMarkdownLink(Uri.parse('http://example.test/a')), true);
    expect(isSafeMarkdownLink(Uri.parse('https://example.test/a')), true);
    expect(isSafeMarkdownLink(Uri.parse('mailto:a@mail.test')), false);
    expect(isSafeMarkdownLink(Uri.parse('javascript:alert(1)')), false);
    expect(isSafeMarkdownLink(Uri.parse('file:///etc/passwd')), false);
    expect(isSafeMarkdownLink(Uri.parse('data:text/plain,hi')), false);
    expect(isSafeMarkdownLink(Uri.parse('/a/b')), false);
    expect(isSafeMarkdownLink(Uri.parse('a.html')), false);
  });

  testWidgets('tapping an https link opens it once', (tester) async {
    final opener = LinkOpenerFake();
    await pump(tester, '[go](https://example.test/x)', opener: opener);
    await tapSpan(tester, 'go');
    expect(opener.opened, [Uri.parse('https://example.test/x')]);
  });

  testWidgets('tapping an unsafe link opens nothing', (tester) async {
    final opener = LinkOpenerFake();
    await pump(tester, '[bad](javascript:alert(1))', opener: opener);
    await tapSpan(tester, 'bad');
    expect(opener.opened, isEmpty);

    await pump(tester, '[m](mailto:a@mail.test)', opener: opener);
    await tapSpan(tester, 'm');
    expect(opener.opened, isEmpty);

    await pump(tester, '[f](file:///etc/passwd)', opener: opener);
    await tapSpan(tester, 'f');
    expect(opener.opened, isEmpty);
  });

  testWidgets('image builds no Image widget and shows alt text', (
    tester,
  ) async {
    await pump(tester, '![pic](https://example.test/a.png)');
    expect(find.byType(Image), findsNothing);
    final text = allText(tester);
    expect(text, contains('pic'));
    expect(text, isNot(contains('example.test')));
  });

  testWidgets('image with empty alt shows nothing', (tester) async {
    await pump(tester, '![](https://example.test/a.png)');
    expect(find.byType(Image), findsNothing);
    final text = allText(tester).trim();
    expect(text, isEmpty);
    expect(text, isNot(contains('example.test')));
    expect(text, isNot(contains('png')));
  });

  testWidgets('selectable renders SelectableText.rich', (tester) async {
    await pump(tester, 'hello **world**', selectable: true);
    expect(find.byType(SelectableText), findsWidgets);
    expect(
      find.byWidgetPredicate((w) => w is SelectableText && w.data == null),
      findsWidgets,
    );
  });

  testWidgets('not selectable by default', (tester) async {
    await pump(tester, 'hello **world**', selectable: false);
    expect(find.byType(SelectableText), findsNothing);
  });
}
