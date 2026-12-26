import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_id_links.dart';

/// The number of a question, mock or task, small; a long press offers Copy.
/// With [below] set, the press area reaches down instead of up.
class AdminNumber extends StatelessWidget {
  const AdminNumber(this.number, {super.key, this.below = 0});
  final String number;
  final double below;

  @override
  Widget build(BuildContext context) {
    return _ReachUp(
      label: number,
      below: below,
      onLongPress: (at) => _menu(context, at),
      child: Text(
        adminWholeId(number),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    final box = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final messenger = ScaffoldMessenger.of(context);
    final l = AppLocalizations.of(context);
    final picked = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(at & Size.zero, Offset.zero & box.size),
      items: [PopupMenuItem(value: true, child: Text(l.adminCopy))],
    );
    if (picked == true) {
      await Clipboard.setData(ClipboardData(text: number));
      messenger.showSnackBar(SnackBar(content: Text(l.adminCopied)));
    }
  }
}

/// Takes only its child's height in the layout, but is long-pressed (and read
/// out) in an area 48 high that reaches up over what stands above it.
class _ReachUp extends SingleChildRenderObjectWidget {
  const _ReachUp({
    required this.label,
    required this.onLongPress,
    required super.child,
    this.below = 0,
  });

  final String label;
  final double below;
  final ValueChanged<Offset> onLongPress;

  @override
  _RenderReachUp createRenderObject(BuildContext context) =>
      _RenderReachUp(label, onLongPress, below);

  @override
  void updateRenderObject(BuildContext context, _RenderReachUp renderObject) {
    renderObject
      ..label = label
      ..below = below
      ..onLongPress = onLongPress;
  }
}

class _RenderReachUp extends RenderProxyBox {
  _RenderReachUp(this._label, this.onLongPress, this._below);

  ValueChanged<Offset> onLongPress;
  double _below;
  set below(double value) {
    if (_below == value) return;
    _below = value;
    markNeedsSemanticsUpdate();
  }

  String _label;
  set label(String value) {
    if (_label == value) return;
    _label = value;
    markNeedsSemanticsUpdate();
  }

  late final LongPressGestureRecognizer _press = LongPressGestureRecognizer()
    ..onLongPressStart = (d) => onLongPress(d.globalPosition);

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  // Parents test hits against their own box: the reach counts only inside them.
  Rect get _reach => Rect.fromLTRB(
    0,
    _below > 0 ? 0 : size.height - 48,
    size.width < 48 ? 48 : size.width,
    size.height + _below,
  );

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_reach.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    // Above its own box it lets what is underneath be tapped too.
    return size.contains(position);
  }

  @override
  void handleEvent(PointerEvent event, covariant BoxHitTestEntry entry) {
    if (event is PointerDownEvent) _press.addPointer(event);
  }

  @override
  Rect get semanticBounds => _reach;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..label = _label
      ..textDirection = TextDirection.ltr
      ..onLongPress = () =>
          onLongPress(localToGlobal(size.center(Offset.zero)));
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {}
}
