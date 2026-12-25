import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Builds only the rows near the screen, so the list can open at older[0]
/// without building the rows far away from it.
class AdminAnchoredList extends StatefulWidget {
  const AdminAnchoredList({
    super.key,
    required this.older,
    required this.newer,
    required this.padding,
    this.sends = 0,
    this.below,
    this.start = 0,
    this.onPlace,
  });

  final List<Widget> older;
  final List<Widget> newer;
  final EdgeInsets padding;

  /// How often the owner sent something; each rise scrolls to the newest end.
  final int sends;

  /// What stands right under the list; when it changes, the messages keep
  /// their place.
  final Object? below;

  /// How far the list is scrolled up from its newest end when it opens.
  final double start;

  /// Told each new place (distance from the newest end).
  final ValueChanged<double>? onPlace;

  @override
  State<AdminAnchoredList> createState() => _AdminAnchoredListState();
}

class _AdminAnchoredListState extends State<AdminAnchoredList> {
  final GlobalKey _center = GlobalKey();
  final GlobalKey _olderRows = GlobalKey();
  final GlobalKey _newerRows = GlobalKey();

  late final _AnchoredController _controller = _AnchoredController(
    olderExtent: _olderExtent,
    placeOf: _placeOf,
    rowAt: _rowAt,
    start: widget.start,
  );

  void _report(ScrollMetrics m) =>
      widget.onPlace?.call(m.pixels - m.minScrollExtent);

  @override
  void initState() {
    super.initState();
    widget.onPlace?.call(widget.start);
  }

  double? _olderExtent() {
    return (_center.currentContext?.findRenderObject() as RenderSliver?)
        ?.geometry
        ?.scrollExtent;
  }

  RenderSliverMultiBoxAdaptor? _rows(GlobalKey key) =>
      key.currentContext?.findRenderObject() as RenderSliverMultiBoxAdaptor?;

  /// Where [row] starts, counted from the anchor (newer rows: below zero);
  /// null when it is not in the list any more.
  double? _placeOf(RenderBox row) {
    final data = row.parentData;
    if (!row.attached ||
        data is! SliverMultiBoxAdaptorParentData ||
        data.keptAlive) {
      return null;
    }
    final offset = data.layoutOffset;
    if (offset == null) return null;
    return row.parent == _rows(_newerRows) ? -offset : offset;
  }

  /// The row at [place].
  RenderBox? _rowAt(double place) {
    final rows = _rows(place < 0 ? _newerRows : _olderRows);
    RenderBox? found;
    for (var row = rows?.firstChild; row != null; row = rows!.childAfter(row)) {
      if ((_placeOf(row) ?? double.infinity).abs() > place.abs()) break;
      found = row;
    }
    return found;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AdminAnchoredList old) {
    super.didUpdateWidget(old);
    if (widget.below != old.below && _controller.hasClients) {
      (_controller.position as _AnchoredPosition).keepOnResize = true;
    }
    if (widget.sends == old.sends) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      _controller.jumpTo(_controller.position.minScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final padding = widget.padding;
    // The bottom gap is outside the list: inside it, the first newer row would
    // move the older ones.
    return Padding(
      padding: EdgeInsets.only(bottom: padding.bottom),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          if (n.depth == 0) _report(n.metrics);
          return false;
        },
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) {
            if (n.depth == 0) _report(n.metrics);
            return false;
          },
          child: CustomScrollView(
            reverse: true,
            controller: _controller,
            center: _center,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.only(
                  left: padding.left,
                  right: padding.right,
                ),
                sliver: SliverList(
                  key: _newerRows,
                  delegate: SliverChildListDelegate(widget.newer),
                ),
              ),
              SliverPadding(
                key: _center,
                padding: EdgeInsets.fromLTRB(
                  padding.left,
                  padding.top,
                  padding.right,
                  0,
                ),
                sliver: SliverList(
                  key: _olderRows,
                  delegate: SliverChildListDelegate(widget.older),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnchoredController extends ScrollController {
  _AnchoredController({
    required this.olderExtent,
    required this.placeOf,
    required this.rowAt,
    required this.start,
  }) : super(keepScrollOffset: false);

  final double start;

  final double? Function() olderExtent;
  final double? Function(RenderBox) placeOf;
  final RenderBox? Function(double) rowAt;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _AnchoredPosition(
      physics: physics,
      context: context,
      oldPosition: oldPosition,
      olderExtent: olderExtent,
      placeOf: placeOf,
      rowAt: rowAt,
      start: start,
    );
  }
}

class _AnchoredPosition extends ScrollPositionWithSingleContext {
  _AnchoredPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.olderExtent,
    required this.placeOf,
    required this.rowAt,
    required double start,
  }) : super(initialPixels: start, keepScrollOffset: false);

  final double? Function() olderExtent;
  final double? Function(RenderBox) placeOf;
  final RenderBox? Function(double) rowAt;

  /// The next change of the list's height comes from what stands under it.
  bool keepOnResize = false;

  // The row in the middle of the screen after the last layout, and its place.
  RenderBox? _read;
  double _readAt = 0;
  // What the rows themselves corrected since then.
  double _corrected = 0;

  @override
  void correctBy(double correction) {
    _corrected += correction;
    super.correctBy(correction);
  }

  @override
  bool applyViewportDimension(double viewportDimension) {
    if (keepOnResize &&
        hasViewportDimension &&
        hasContentDimensions &&
        hasPixels &&
        pixels > minScrollExtent) {
      final grown = viewportDimension - this.viewportDimension;
      correctPixels(math.max(minScrollExtent, pixels - grown));
    }
    keepOnResize = false;
    return super.applyViewportDimension(viewportDimension);
  }

  @override
  bool applyContentDimensions(double minExtent, double maxExtent) {
    final older = olderExtent();
    if (older != null && older < viewportDimension) {
      maxExtent = math.max(minExtent, older - viewportDimension);
    }
    if (hasContentDimensions &&
        hasPixels &&
        pixels <= minScrollExtent &&
        minExtent < minScrollExtent) {
      correctPixels(minExtent);
      super.applyContentDimensions(minExtent, maxExtent);
      return false;
    }
    // Not at the end: the row being read stays where it is.
    if (_read case final row?
        when hasContentDimensions && hasPixels && pixels > minScrollExtent) {
      final place = placeOf(row);
      final moved = place == null ? 0.0 : place - _readAt - _corrected;
      if (moved.abs() > precisionErrorTolerance) {
        _readAt = place!;
        _corrected = 0;
        super.correctBy(math.max(minExtent, pixels + moved) - pixels);
        super.applyContentDimensions(minExtent, maxExtent);
        return false;
      }
    }
    final done = super.applyContentDimensions(minExtent, maxExtent);
    if (done) {
      _read = rowAt(pixels + viewportDimension / 2);
      _readAt = _read == null ? 0 : placeOf(_read!) ?? 0;
      _corrected = 0;
    }
    return done;
  }
}
