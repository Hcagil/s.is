import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/chat/application/chat_controllers.dart';
import 'theme.dart';

final _globPattern = RegExp(
  r'(\*{1,2}/[\w./*-]*|[\w./-]*/\*{1,2}[\w./*-]*|\*\.[\w-]+)',
);
final _codeSpanPattern = RegExp(r'`[^`\n]*`');

/// Wraps file globs in backticks so their stars are not read as italics.
/// Existing inline code is left untouched.
/// Same rule as the desk panel's shieldGlobs (sis-panels hooks/register.tsx).
String shieldGlobs(String text) {
  return text.splitMapJoin(
    _codeSpanPattern,
    onMatch: (m) => m[0]!,
    onNonMatch: (s) => s.replaceAllMapped(_globPattern, (m) => '`${m[1]}`'),
  );
}

/// Only web links may be opened from markdown.
bool isSafeMarkdownLink(Uri uri) {
  return const {'http', 'https'}.contains(uri.scheme);
}

/// Wraps code lines to fit within a given column width.
@visibleForTesting
String wrapCodeLines(String code, int cols, {int indent = 2}) {
  final width = cols < indent + 2 ? indent + 2 : cols;
  final pad = ' ' * indent;
  final out = <String>[];
  for (final line in code.split('\n')) {
    var rest = line;
    var room = width;
    var first = true;
    while (rest.length > room) {
      final space = rest.lastIndexOf(' ', room - 1);
      final cut = space > room ~/ 2 ? space + 1 : room;
      out.add((first ? '' : pad) + rest.substring(0, cut));
      rest = rest.substring(cut);
      rest = rest.replaceFirst(RegExp(r'^ +'), '');
      if (first) {
        first = false;
        room = width - indent;
      }
    }
    out.add((first ? '' : pad) + rest);
  }
  return out.join('\n');
}

/// Code blocks wrap at the available width; continued lines are indented.
class _WrappingCodeBuilder extends MarkdownElementBuilder {
  _WrappingCodeBuilder({required this.style, required this.selectable});

  final TextStyle style;
  final bool selectable;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent;
    final text = code.endsWith('\n')
        ? code.substring(0, code.length - 1)
        : code;

    return Padding(
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.maxWidth.isFinite) {
            return SelectableText(text, style: style);
          }
          final painter = TextPainter(
            text: TextSpan(text: '0', style: style),
            textDirection: TextDirection.ltr,
          );
          painter.layout();
          final charWidth = painter.maxIntrinsicWidth;
          final cols = (constraints.maxWidth / charWidth).floor();
          painter.dispose();
          final wrapped = wrapCodeLines(text, cols);
          return selectable
              ? SelectableText(wrapped, style: style)
              : Text(wrapped, style: style);
        },
      ),
    );
  }
}

/// Renders chat markdown with the app colours. Images are never loaded;
/// their alt text is shown instead.
class SisMarkdown extends ConsumerWidget {
  const SisMarkdown(
    this.text, {
    super.key,
    this.color,
    this.selectable = false,
    this.onOtherLink,
    this.keepBreaks = false,
  });

  /// A single line break in [text] stays a line break (Talk).
  final bool keepBreaks;

  final String text;
  final Color? color;
  final bool selectable;

  /// Called with the href of a link that is not a web link (the caller's own in-app links); such links are ignored when null.
  final ValueChanged<String>? onOtherLink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brand = SisBrand.of(context);
    final c = color ?? brand.text;
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final body = base.copyWith(color: c);
    final heading = body.copyWith(fontWeight: FontWeight.w700);

    final codeStyle = base.copyWith(
      color: c,
      fontFamily: 'monospace',
      backgroundColor: brand.surfaceHigh,
    );

    return MarkdownBody(
      data: shieldGlobs(text),
      selectable: selectable,
      softLineBreak: keepBreaks,
      builders: {
        'pre': _WrappingCodeBuilder(style: codeStyle, selectable: selectable),
      },
      styleSheet: MarkdownStyleSheet(
        p: body,
        a: base.copyWith(
          color: brand.brand,
          decoration: TextDecoration.underline,
        ),
        code: codeStyle,
        codeblockDecoration: BoxDecoration(
          color: brand.surfaceHigh,
          borderRadius: BorderRadius.circular(8),
        ),
        h1: heading,
        h2: heading,
        h3: heading,
        h4: heading,
        h5: heading,
        h6: heading,
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableBorder: TableBorder.all(color: brand.line),
        blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(color: brand.line, width: 3)),
        ),
      ),
      onTapLink: (label, href, title) {
        final uri = href == null ? null : Uri.tryParse(href);
        if (uri == null) return;
        if (!isSafeMarkdownLink(uri)) {
          onOtherLink?.call(href!);
          return;
        }
        unawaited(ref.read(linkOpenerProvider).open(uri));
      },
      imageBuilder: (uri, title, alt) => (alt == null || alt.isEmpty)
          ? const SizedBox.shrink()
          : Text(alt, style: TextStyle(color: brand.muted)),
    );
  }
}
