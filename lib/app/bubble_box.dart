import 'package:flutter/material.dart';

import 'panel_look.dart';
import 'theme.dart';
import 'tokens.dart';

/// A chat bubble's box: side, width, shape and colours. The caller gives the content.
class SisBubbleBox extends StatelessWidget {
  const SisBubbleBox({
    super.key,
    required this.mine,
    required this.child,
    this.boxKey,
  });

  final bool mine;
  final Widget child;
  final Key? boxKey;

  static Color timeInk(SisBrand t, {required bool mine}) =>
      mine ? t.onMine : t.onTheirs.withValues(alpha: SisTokens.timeOpacity);

  // Laid out on both sides, so mine and theirs wrap their words alike.
  static const _border = 1.5;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    const r = Radius.circular(SisSizes.radiusBubble);
    const tail = Radius.circular(SisSizes.radiusBubbleTail);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: boxKey,
        margin: EdgeInsets.symmetric(
          vertical: Theme.of(context).extension<PanelSpace>()?.bubbleGap ?? 3,
        ),
        // The border adds to the padding: 12 by 8 in all.
        padding: const EdgeInsets.symmetric(
          horizontal: 12 - _border,
          vertical: 8 - _border,
        ),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        decoration: BoxDecoration(
          color: mine ? null : t.theirs,
          gradient: mine ? t.mineGradient : null,
          borderRadius: BorderRadius.only(
            topLeft: r,
            topRight: r,
            bottomLeft: mine ? r : tail,
            bottomRight: mine ? tail : r,
          ),
          border: Border.all(
            width: _border,
            color: mine
                ? Colors.transparent
                : t.theirsStroke ?? Colors.transparent,
          ),
        ),
        child: child,
      ),
    );
  }
}
