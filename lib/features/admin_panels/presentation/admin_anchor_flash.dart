import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../app/tokens.dart';

/// A Talk row that scrolls itself into the middle of the list once when it
/// is first built and lights up for a moment (an id link opened the
/// conversation at this message).
class AdminAnchorFlash extends StatefulWidget {
  const AdminAnchorFlash({super.key, required this.child});

  final Widget child;

  @override
  State<AdminAnchorFlash> createState() => _AdminAnchorFlashState();
}

class _AdminAnchorFlashState extends State<AdminAnchorFlash>
    with AutomaticKeepAliveClientMixin {
  // Kept once built: scrolling back must not light it or jump to it again.
  @override
  bool get wantKeepAlive => true;

  bool _lit = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(() async {
          // One frame more: the glass header's real height is measured then.
          WidgetsBinding.instance.scheduleFrame();
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
          final list = Scrollable.of(context);
          final position = list.position;
          final row = context.findRenderObject()! as RenderBox;
          final view = list.context.findRenderObject()! as RenderBox;
          final top = row.localToGlobal(Offset.zero, ancestor: view).dy;
          final covered = MediaQuery.paddingOf(context);
          final free = view.size.height - covered.bottom;
          // Reversed list: more pixels moves the rows down.
          // A message too tall for the free room starts right below the header.
          final at = math.max(covered.top, (free - row.size.height) / 2);
          final to = position.pixels + at - top;
          await position.animateTo(
            to.clamp(position.minScrollExtent, position.maxScrollExtent),
            duration: const Duration(milliseconds: 300),
            curve: Curves.ease,
          );
        }());
      }
    });
    _timer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _lit = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      decoration: BoxDecoration(
        color: _lit
            ? SisBrand.of(context).brand.withValues(alpha: 0.25)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(SisSizes.radiusCard),
      ),
      child: widget.child,
    );
  }
}
