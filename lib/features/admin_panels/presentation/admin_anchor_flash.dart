import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme.dart';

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
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 300),
          ),
        );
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
        borderRadius: BorderRadius.circular(16),
      ),
      child: widget.child,
    );
  }
}
