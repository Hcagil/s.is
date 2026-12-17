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

/// Only web and mail links may be opened from markdown.
bool isSafeMarkdownLink(Uri uri) {
  return const {'http', 'https', 'mailto'}.contains(uri.scheme);
}

/// Renders chat markdown with the app colours. Images are never loaded;
/// their alt text is shown instead.
class SisMarkdown extends ConsumerWidget {
  const SisMarkdown(
    this.text, {
    super.key,
    this.color,
    this.selectable = false,
  });

  final String text;
  final Color? color;
  final bool selectable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brand = SisBrand.of(context);
    final c = color ?? brand.text;
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final body = base.copyWith(color: c);
    final heading = body.copyWith(fontWeight: FontWeight.w700);

    return MarkdownBody(
      data: shieldGlobs(text),
      selectable: selectable,
      styleSheet: MarkdownStyleSheet(
        p: body,
        a: base.copyWith(
          color: brand.brand,
          decoration: TextDecoration.underline,
        ),
        code: base.copyWith(
          color: c,
          fontFamily: 'monospace',
          backgroundColor: brand.surfaceHigh,
        ),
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
        if (uri == null || !isSafeMarkdownLink(uri)) return;
        unawaited(ref.read(linkOpenerProvider).open(uri));
      },
      imageBuilder: (uri, title, alt) => (alt == null || alt.isEmpty)
          ? const SizedBox.shrink()
          : Text(alt, style: TextStyle(color: brand.muted)),
    );
  }
}
