import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../domain/admin_id_links.dart';

/// [whole] with only its [name] part cut when there is no room.
class AdminCutName extends StatelessWidget {
  const AdminCutName(
    this.whole, {
    super.key,
    required this.name,
    this.style,
    this.maxLines = 1,
    this.below = false,
    this.numberStyle,
  });

  final String whole;
  final String name;
  final TextStyle? style;
  final int maxLines;
  final bool below;
  final TextStyle? numberStyle;

  @override
  Widget build(BuildContext context) {
    final at = whole.indexOf(name);
    if (at < 0 || name.isEmpty) {
      return Text(
        whole,
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }
    // From 1.4x letters the number has its own line, so it is never lost.
    final large = MediaQuery.textScalerOf(context).scale(10) > 13.9;
    final tail = whole.substring(at + name.length).replaceAll(' ', '\u00a0');
    final number = tail.replaceFirst(RegExp(r'^[\s\u00a0]*·[\s\u00a0]*'), '');
    // Over an open keyboard there is no room for two lines: the number alone.
    if (large && View.of(context).viewInsets.bottom > 0) {
      return Semantics(
        label: whole,
        excludeSemantics: true,
        child: Text(
          adminWholeId(number),
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }
    final start = whole.substring(0, at + name.length);
    return Semantics(
      label: whole,
      excludeSemantics: true,
      child: large || below
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  start,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                // Shrinks rather than losing its end.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    adminWholeId(number),
                    style: numberStyle ?? style,
                  ),
                ),
              ],
            )
          : _CutRow(
              children: [
                Text(
                  start,
                  style: style,
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(adminWholeId(tail), style: numberStyle ?? style),
              ],
            ),
    );
  }
}

/// The name part gets what the rest leaves over; with no room beside it
/// (very large letters) the rest goes below. A render object, because the
/// parents ask for sizes a LayoutBuilder cannot give.
class _CutRow extends MultiChildRenderObjectWidget {
  const _CutRow({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCutRow();
}

class _CutData extends ContainerBoxParentData<RenderBox> {}

class _RenderCutRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CutData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CutData> {
  Size _layout(
    BoxConstraints c,
    ChildLayouter layoutChild, {
    bool place = false,
  }) {
    final name = firstChild!;
    final end = lastChild!;
    final e = layoutChild(end, BoxConstraints(maxWidth: c.maxWidth));
    final room = c.maxWidth - e.width;
    final beside = room >= 32;
    final n = layoutChild(
      name,
      BoxConstraints(maxWidth: beside ? room : c.maxWidth),
    );
    final size = c.constrain(
      beside
          ? Size(n.width + e.width, math.max(n.height, e.height))
          : Size(math.max(n.width, e.width), n.height + e.height),
    );
    if (place) {
      (name.parentData! as _CutData).offset = beside
          ? Offset(0, size.height - n.height)
          : Offset.zero;
      (end.parentData! as _CutData).offset = beside
          ? Offset(n.width, size.height - e.height)
          : Offset(0, n.height);
    }
    return size;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CutData) child.parentData = _CutData();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layout(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  void performLayout() {
    size = _layout(constraints, ChildLayoutHelper.layoutChild, place: true);
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      lastChild!.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild!.getMaxIntrinsicWidth(double.infinity) +
      lastChild!.getMaxIntrinsicWidth(double.infinity);

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
