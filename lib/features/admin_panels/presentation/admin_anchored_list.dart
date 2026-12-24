import 'dart:math' as math;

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
  });

  final List<Widget> older;
  final List<Widget> newer;
  final EdgeInsets padding;

  /// How often the owner sent something; each rise scrolls to the newest end.
  final int sends;

  @override
  State<AdminAnchoredList> createState() => _AdminAnchoredListState();
}

class _AdminAnchoredListState extends State<AdminAnchoredList> {
  final GlobalKey _center = GlobalKey();

  late final _AnchoredController _controller = _AnchoredController(
    olderExtent: _olderExtent,
  );

  double? _olderExtent() {
    return (_center.currentContext?.findRenderObject() as RenderSliver?)
        ?.geometry
        ?.scrollExtent;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AdminAnchoredList old) {
    super.didUpdateWidget(old);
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
      child: CustomScrollView(
        reverse: true,
        controller: _controller,
        center: _center,
        slivers: [
          SliverPadding(
            padding: EdgeInsets.only(left: padding.left, right: padding.right),
            sliver: SliverList(delegate: SliverChildListDelegate(widget.newer)),
          ),
          SliverPadding(
            key: _center,
            padding: EdgeInsets.fromLTRB(
              padding.left,
              padding.top,
              padding.right,
              0,
            ),
            sliver: SliverList(delegate: SliverChildListDelegate(widget.older)),
          ),
        ],
      ),
    );
  }
}

class _AnchoredController extends ScrollController {
  _AnchoredController({required this.olderExtent})
    : super(keepScrollOffset: false);

  final double? Function() olderExtent;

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
    );
  }
}

class _AnchoredPosition extends ScrollPositionWithSingleContext {
  _AnchoredPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.olderExtent,
  }) : super(initialPixels: 0.0, keepScrollOffset: false);

  final double? Function() olderExtent;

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
    return super.applyContentDimensions(minExtent, maxExtent);
  }
}
