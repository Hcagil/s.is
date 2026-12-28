import 'dart:async';

import 'package:flutter/material.dart';

import 'new_theme.dart';
import 'theme.dart';

/// A floating pill under the header: the one way SIS reports a result of
/// something the member just did (replaces every SnackBar). Announced to
/// screen readers via [Semantics.liveRegion]; dismisses itself.
class SisNotice extends StatelessWidget {
  const SisNotice({super.key, required this.message, required this.isError});

  final String message;
  final bool isError;

  /// Short ones stay 2 s, longer ones by length up to 7 s, an error at least
  /// 4 s.
  static Duration durationFor(String message, {required bool isError}) =>
      Duration(
        milliseconds: (message.length * 60).clamp(isError ? 4000 : 2000, 7000),
      );

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    return Semantics(
      liveRegion: true,
      label: message,
      // Otherwise the visible Text's own label merges in too, and a screen
      // reader hears the message twice.
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 18, 8),
            decoration: BoxDecoration(
              color: t.surface,
              // One line is still a pill; four do not run into the corners.
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: t.line),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .12),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isError ? t.danger : null,
                    gradient: isError ? null : t.gradient,
                  ),
                  child: Icon(
                    isError ? Icons.priority_high_rounded : Icons.check_rounded,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    message,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Calls [onExpired] after [after]; the timer goes with the widget.
class _Expires extends StatefulWidget {
  const _Expires({
    required this.after,
    required this.onExpired,
    required this.child,
  });

  final Duration after;
  final VoidCallback onExpired;
  final Widget child;

  @override
  State<_Expires> createState() => _ExpiresState();
}

class _ExpiresState extends State<_Expires> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.after, widget.onExpired);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Takes the notice now showing away.
VoidCallback? _dismissNotice;

/// Shows [message] as a [SisNotice] under the header for a time that grows
/// with its length; it replaces the one before. The one way to show a notice; do not call ScaffoldMessenger/SnackBar directly.
void showSisNotice(
  BuildContext context,
  String message, {
  bool isError = false,
  Key? noticeKey,
}) => showSisNoticeOn(
  Overlay.of(context, rootOverlay: true),
  message,
  isError: isError,
  noticeKey: noticeKey,
  keep: sisKeepLook(context),
);

/// [showSisNotice] for a caller whose widget may be gone by the time it speaks.
void showSisNoticeOn(
  OverlayState overlay,
  String message, {
  bool isError = false,
  Key? noticeKey,
  Widget Function(Widget)? keep,
}) {
  late final OverlayEntry entry;
  void dismiss() {
    _dismissNotice = null;
    entry.remove();
  }

  entry = OverlayEntry(
    builder: (context) => Positioned(
      top: MediaQuery.paddingOf(context).top + 64,
      left: 24,
      right: 24,
      child: _Expires(
        after: SisNotice.durationFor(message, isError: isError),
        onExpired: dismiss,
        // It stays for seconds now: taps go through to what is under it.
        child: IgnorePointer(
          child: Center(
            child: (keep ?? (child) => child)(
              SisNotice(key: noticeKey, message: message, isError: isError),
            ),
          ),
        ),
      ),
    ),
  );
  _dismissNotice?.call();
  overlay.insert(entry);
  _dismissNotice = dismiss;
}
