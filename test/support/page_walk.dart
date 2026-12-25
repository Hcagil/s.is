import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Returns a list of strings describing any kind faults found in the
/// widget tree. A kind fault is a text element whose style does not match
/// one of the allowed combinations.
List<String> kindFaults(
  WidgetTester t, {
  bool Function(String text, TextStyle style)? allow,
}) {
  final List<String> faults = [];

  void visit(InlineSpan span, TextStyle inherited) {
    if (span is TextSpan) {
      final style = inherited.merge(span.style);
      if (style.fontFamily != null && style.fontFamily!.contains('Icons')) {
        return;
      }
      final text = span.text;
      if (text != null && text.trim().isNotEmpty) {
        final fontSize = style.fontSize ?? 0;
        final fontWeight = style.fontWeight ?? FontWeight.w400;
        final lineHeight = style.height != null
            ? fontSize * style.height!
            : fontSize; // fallback if height not set
        final allowed = [
          _StyleSpec(18, FontWeight.w700, 24),
          _StyleSpec(16, FontWeight.w700, 24),
          _StyleSpec(16, FontWeight.w400, 24),
          _StyleSpec(14, FontWeight.w400, 20),
          _StyleSpec(14, FontWeight.w500, 20),
          _StyleSpec(13, FontWeight.w400, 16),
        ];
        final matches = allowed.any(
          (spec) =>
              spec.fontSize == fontSize &&
              spec.fontWeight == fontWeight &&
              (spec.lineHeight - lineHeight).abs() <= 0.2,
        );
        if (!matches && (allow == null || !allow(text, style))) {
          faults.add(
            'kind: "$text" is ${fontSize.toInt()}/${fontWeight}/${lineHeight.toInt()}',
          );
        }
      }
      if (span.children != null) {
        for (final child in span.children!) {
          visit(child, style);
        }
      }
    }
  }

  for (final e in find.byType(RichText).evaluate()) {
    final rp = e.renderObject as RenderParagraph;
    visit(rp.text, rp.text.style ?? const TextStyle());
  }

  for (final e in find.byType(EditableText).evaluate()) {
    final widget = e.widget as EditableText;
    final style = widget.style ?? const TextStyle();
    if (style.fontFamily != null && style.fontFamily!.contains('Icons')) {
      continue;
    }
    final text = widget.controller.text;
    if (text.trim().isNotEmpty) {
      final fontSize = style.fontSize ?? 0;
      final fontWeight = style.fontWeight ?? FontWeight.w400;
      final lineHeight = style.height != null
          ? fontSize * style.height!
          : fontSize;
      final allowed = [
        _StyleSpec(18, FontWeight.w700, 24),
        _StyleSpec(16, FontWeight.w700, 24),
        _StyleSpec(16, FontWeight.w400, 24),
        _StyleSpec(14, FontWeight.w400, 20),
        _StyleSpec(14, FontWeight.w500, 20),
        _StyleSpec(13, FontWeight.w400, 16),
      ];
      final matches = allowed.any(
        (spec) =>
            spec.fontSize == fontSize &&
            spec.fontWeight == fontWeight &&
            (spec.lineHeight - lineHeight).abs() <= 0.2,
      );
      if (!matches && (allow == null || !allow(text, style))) {
        faults.add(
          'kind: "$text" is ${fontSize.toInt()}/${fontWeight}/${lineHeight.toInt()}',
        );
      }
    }
  }

  return faults;
}

/// The app's own font: the test font is much wider than any real one.
Future<void> loadAppFonts() async {
  final inter = FontLoader('Inter');
  for (final w in [400, 500, 600, 700]) {
    inter.addFont(
      File('assets/fonts/Inter-$w.ttf')
          .readAsBytes()
          .then(ByteData.sublistView),
    );
  }
  await inter.load();
}

class _StyleSpec {
  final double fontSize;
  final FontWeight fontWeight;
  final double lineHeight;
  const _StyleSpec(this.fontSize, this.fontWeight, this.lineHeight);
}

/// Returns a list of strings describing any cut faults found in the
/// widget tree. A cut fault is a text element that is truncated.
List<String> cutFaults(
  WidgetTester t, {
  bool Function(String text, int? maxLines)? allow,
}) {
  final List<String> faults = [];

  for (final e in find.byType(RichText).evaluate()) {
    final rp = e.renderObject as RenderParagraph;
    final text = rp.text.toPlainText();
    if (rp.text.style?.fontFamily != null &&
        rp.text.style!.fontFamily!.contains('Icons')) {
      continue;
    }
    final cut =
        rp.didExceedMaxLines ||
        (!rp.softWrap &&
            rp.getMaxIntrinsicWidth(double.infinity) > rp.size.width + 0.5);
    if (cut && (allow == null || !allow(text, rp.maxLines))) {
      faults.add('cut: "$text"');
    }
  }

  return faults;
}

/// Returns a list of strings describing all page faults found in the
/// widget tree, including kind, cut, touch, contrast and layout faults.
Future<List<String>> pageFaults(
  WidgetTester t, {
  bool Function(String, TextStyle)? allowKind,
  bool Function(String, int?)? allowCut,
  bool Function(String node)? skipTouch,
  bool contrast = true,
}) async {
  final List<String> faults = [];
  final handle = t.ensureSemantics();

  faults.addAll(kindFaults(t, allow: allowKind));
  faults.addAll(cutFaults(t, allow: allowCut));

  final tap = await const MinimumTapTargetGuideline(
    size: Size(1, 48),
    link: 'https://m3.material.io',
  ).evaluate(t);
  if (!tap.passed) {
    // Selectable text is a read-only text field to the guideline, not a control.
    final nodes = tap.reason!
        .split('SemanticsNode#')
        .skip(1)
        .where(
          (n) => !n.contains('isReadOnly') && !(skipTouch?.call(n) ?? false),
        );
    if (nodes.isNotEmpty) {
      faults.add('touch: SemanticsNode#${nodes.join('SemanticsNode#')}');
    }
  }

  // Off with the app's font loaded: thin glyphs make it pick an edge tint.
  if (contrast) {
    final con = await textContrastGuideline.evaluate(t);
    if (!con.passed) {
      faults.add('contrast: ${con.reason}');
    }
  }

  final Object? error = t.takeException();
  if (error != null) {
    faults.add('layout: $error');
  }

  handle.dispose();
  return faults;
}
