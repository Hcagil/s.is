import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../app/tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../../appearance/domain/contrast.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_mock_undo.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_mock_approval.dart';

/// The admin notice bar: shows the last mock action with an undo, retry, or nothing.
class AdminUndoBar extends ConsumerStatefulWidget {
  const AdminUndoBar({
    super.key,
    this.safeBottom = true,
    this.rowOnScreen = false,
  });

  final bool safeBottom;

  /// The mock's row is on the screen here: it says "Not sent" itself.
  final bool rowOnScreen;

  @override
  ConsumerState<AdminUndoBar> createState() => _AdminUndoBarState();
}

class _AdminUndoBarState extends ConsumerState<AdminUndoBar> {
  AdminMockNotice? _shown;
  Timer? _timer;
  late final AdminMockUndo _undo;

  @override
  void initState() {
    super.initState();
    _undo = ref.read(adminMockUndoProvider.notifier);
  }

  @override
  Widget build(BuildContext context) {
    final n = ref.watch(adminMockUndoProvider);
    final entry = ref.watch(
      adminFilesProvider.select(
        (s) => s.where((e) => e.id == n?.entryId).firstOrNull,
      ),
    );
    final dash = ref.watch(
      adminPanelsProvider.select((s) => s.snapshot.dashboard),
    );
    final lineRefused = ref.watch(
      adminPanelsProvider.select((s) {
        final e = entry;
        if (e?.mock == null) {
          return false;
        }
        final last = s.answers
            .where(
              (a) =>
                  a.kind == 'talk' &&
                  a.conv == e!.conv &&
                  a.message['text'] ==
                      adminMockTakeBackText(e.mock!, e.version),
            )
            .lastOrNull;
        return last?.status == AdminAnswerStatus.notSent;
      }),
    );
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    if (n == null) {
      _timer?.cancel();
      _shown = null;
      return const SizedBox.shrink();
    }
    if (lineRefused && n.kind == AdminMockNoticeKind.takenBack) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _undo.takeBackRefused(n);
      });
    }
    // The rule of takeBack(): a button that can do nothing is not shown.
    final shipping = dash?.mockShipping ?? const <int, int>{};
    final live =
        entry != null &&
        (n.kind == AdminMockNoticeKind.takenBack ||
            (!adminMockIsShipping(entry, shipping) &&
                adminMockIsApproved(entry, dash?.mockApproved ?? const {})));
    if (!live || !current) {
      // Leaving the page ends the notice.
      if (!live || identical(_shown, n)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _undo.dismiss(n);
        });
      }
      return const SizedBox.shrink();
    }
    if (widget.rowOnScreen &&
        lineRefused &&
        n.kind == AdminMockNoticeKind.failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _undo.dismiss(n);
      });
      return const SizedBox.shrink();
    }
    if (!identical(_shown, n)) {
      _shown = n;
      _timer?.cancel();
      _timer = Timer(
        MediaQuery.accessibleNavigationOf(context)
            ? const Duration(seconds: 30)
            : const Duration(seconds: 6),
        () => _undo.dismiss(n),
      );
    }

    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    final message = switch (n.kind) {
      AdminMockNoticeKind.approved => l.adminMockApproved,
      AdminMockNoticeKind.takenBack => l.adminMockTakenBack,
      AdminMockNoticeKind.failed => l.adminMockTakeBackNotSent,
    };
    final label = switch (n.kind) {
      AdminMockNoticeKind.approved => l.adminMockUndo,
      AdminMockNoticeKind.takenBack => null,
      AdminMockNoticeKind.failed => l.adminMockTryAgain,
    };
    final buttonKey = switch (n.kind) {
      AdminMockNoticeKind.approved => const ValueKey('admin-mock-undo'),
      AdminMockNoticeKind.takenBack => null,
      AdminMockNoticeKind.failed => const ValueKey('admin-mock-retry'),
    };

    // The brand colour, moved towards the text colour until it reads here.
    var action = t.brand;
    for (
      var i = 0;
      i < 20 &&
          contrastRatio(action.toARGB32(), t.surfaceHigh.toARGB32()) <
              textMinContrast;
      i++
    ) {
      action = Color.lerp(action, t.text, .1)!;
    }

    // With big letters a word would be cut beside the buttons: they go under it.
    final room =
        MediaQuery.sizeOf(context).width *
        14 /
        MediaQuery.textScalerOf(context).scale(14);
    final under = switch (n.kind) {
      AdminMockNoticeKind.approved => room < 195,
      AdminMockNoticeKind.takenBack => false,
      AdminMockNoticeKind.failed => room < 343,
    };
    final words = Text(
      message,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: t.text),
    );
    final buttons = <Widget>[
      if (label != null) ...[
        TextButton(
          key: buttonKey,
          style:
              TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
              ).copyWith(
                // No tinted box while a pointer only rests on it.
                overlayColor: WidgetStateProperty.resolveWith(
                  (states) =>
                      states.contains(WidgetState.pressed) ||
                          states.contains(WidgetState.focused)
                      ? action.withValues(alpha: .1)
                      : Colors.transparent,
                ),
              ),
          onPressed: () => _undo.takeBack(n.entryId),
          child: Text(label, style: TextStyle(color: action)),
        ),
        const SizedBox(width: 8),
      ],
      IconButton(
        key: const ValueKey('admin-mock-undo-close'),
        tooltip: l.adminPreviewClose,
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
          foregroundColor: t.text,
        ),
        onPressed: () => _undo.dismiss(n),
        icon: const Icon(Icons.close_rounded),
      ),
    ];
    return Semantics(
      liveRegion: true,
      container: true,
      child: SafeArea(
        top: false,
        bottom: widget.safeBottom,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: _HoldDrags(
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                key: const ValueKey('admin-mock-undo-bar'),
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.only(left: 16, right: 4),
                decoration: BoxDecoration(
                  color: t.surfaceHigh,
                  borderRadius: BorderRadius.circular(SisSizes.radiusInput),
                  border: Border.all(color: t.line),
                  boxShadow: [
                    BoxShadow(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? SisPalette.dark.cardShadow
                          : SisPalette.light.cardShadow,
                      blurRadius: 30,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: under
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 12, right: 12),
                            child: words,
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: buttons,
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(child: words),
                          const SizedBox(width: 8),
                          ...buttons,
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    final n = _shown;
    if (n != null) {
      final undo = _undo;
      // Dismiss after this frame: the notifier can already be gone during teardown.
      Future.microtask(() {
        try {
          undo.dismiss(n);
        } catch (_) {}
      });
    }
    super.dispose();
  }
}

/// A drag that starts on [child] ends there: no swipe-back, no scrolling. Taps stay.
class _HoldDrags extends StatefulWidget {
  const _HoldDrags({required this.child});

  final Widget child;

  @override
  State<_HoldDrags> createState() => _HoldDragsState();
}

class _HoldDragsState extends State<_HoldDrags> implements GestureArenaMember {
  final _down = <int, (Offset, GestureArenaEntry)>{};

  @override
  void acceptGesture(int pointer) {}

  @override
  void rejectGesture(int pointer) {}

  void _start(PointerDownEvent e) {
    _down[e.pointer] = (
      e.position,
      GestureBinding.instance.gestureArena.add(e.pointer, this),
    );
  }

  // A Listener hears a move before every recognizer, also the page's edge swipe.
  void _move(PointerMoveEvent e) {
    final d = _down[e.pointer];
    if (d == null || (e.position - d.$1).distance <= kTouchSlop) return;
    _down.remove(e.pointer);
    d.$2.resolve(GestureDisposition.accepted);
  }

  void _end(PointerEvent e) =>
      _down.remove(e.pointer)?.$2.resolve(GestureDisposition.rejected);

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _start,
      onPointerMove: _move,
      onPointerUp: _end,
      onPointerCancel: _end,
      child: widget.child,
    );
  }
}
