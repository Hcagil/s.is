import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// A mock's name with a small "not opened" dot right after its last word.
class AdminDotAfter extends MultiChildRenderObjectWidget {
  AdminDotAfter({super.key, required Widget name, required Widget dot})
    : super(children: [name, dot]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAdminDotAfter();
}

class _DotData extends ContainerBoxParentData<RenderBox> {}

class _RenderAdminDotAfter extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _DotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _DotData> {
  double get _dotWidth => lastChild!.getDryLayout(const BoxConstraints()).width;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _DotData) child.parentData = _DotData();
  }

  @override
  void performLayout() {
    final name = firstChild!;
    final dot = lastChild!;
    final d = ChildLayoutHelper.layoutChild(dot, constraints.loosen());
    final n = ChildLayoutHelper.layoutChild(
      name,
      BoxConstraints(maxWidth: math.max(0.0, constraints.maxWidth - d.width)),
    );

    RenderObject r = name;
    while (r is RenderProxyBox) {
      r = r.child!;
    }
    final para = r is RenderParagraph ? r : null;
    final boxes = para == null
        ? const <TextBox>[]
        : para.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: para.text.toPlainText().length,
            ),
          );

    TextBox? last;
    for (final b in boxes) {
      if (last == null ||
          b.bottom > last.bottom ||
          (b.bottom == last.bottom && b.right > last.right)) {
        last = b;
      }
    }

    var x = n.width;
    var cy = n.height / 2;
    if (last != null) cy = (last.top + last.bottom) / 2;
    if (para != null && !para.didExceedMaxLines && last != null) {
      x = last.right;
    }

    (dot.parentData! as _DotData).offset = Offset(x, cy - d.height / 2);
    (name.parentData! as _DotData).offset = Offset.zero;
    size = constraints.constrain(
      Size(math.max(n.width, x + d.width), n.height),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final d = ChildLayoutHelper.dryLayoutChild(
      lastChild!,
      constraints.loosen(),
    );
    final n = ChildLayoutHelper.dryLayoutChild(
      firstChild!,
      BoxConstraints(maxWidth: math.max(0.0, constraints.maxWidth - d.width)),
    );
    return constraints.constrain(Size(n.width + d.width, n.height));
  }

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => firstChild!.getDryBaseline(
    BoxConstraints(maxWidth: math.max(0.0, constraints.maxWidth - _dotWidth)),
    baseline,
  );

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      firstChild!.getDistanceToActualBaseline(baseline);

  @override
  double computeMinIntrinsicWidth(double height) =>
      firstChild!.getMinIntrinsicWidth(height) + _dotWidth;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild!.getMaxIntrinsicWidth(height) + _dotWidth;

  @override
  double computeMinIntrinsicHeight(double width) =>
      firstChild!.getMinIntrinsicHeight(math.max(0.0, width - _dotWidth));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      firstChild!.getMaxIntrinsicHeight(math.max(0.0, width - _dotWidth));

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
