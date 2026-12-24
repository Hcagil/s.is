import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_mock_undo.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_marks.dart';

/// The admin notice bar: shows the last mock action with an undo, retry, or nothing.
class AdminUndoBar extends ConsumerStatefulWidget {
  const AdminUndoBar({super.key, this.safeBottom = true});

  final bool safeBottom;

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
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    if (n == null) {
      _timer?.cancel();
      _shown = null;
      return const SizedBox.shrink();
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

    final swipe = n.kind != AdminMockNoticeKind.failed;
    final bar = Semantics(
      liveRegion: true,
      container: true,
      onDismiss: swipe ? () => _undo.dismiss(n) : null,
      child: SafeArea(
        top: false,
        bottom: widget.safeBottom,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              key: const ValueKey('admin-mock-undo-bar'),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: t.surfaceHigh,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: t.line),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x8C000000),
                    blurRadius: 30,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      message,
                      style: TextStyle(color: t.text, fontSize: 14),
                    ),
                  ),
                  if (label != null) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      key: buttonKey,
                      onPressed: () => _undo.takeBack(n.entryId),
                      child: Text(
                        label,
                        style: TextStyle(
                          color: t.brand,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!swipe) return bar;
    // Down, towards its edge, as the app's top card goes up; it only removes
    // the bar.
    return Dismissible(
      key: ObjectKey(n),
      direction: DismissDirection.down,
      resizeDuration: null,
      behavior: HitTestBehavior.deferToChild,
      onDismissed: (_) => _undo.dismiss(n),
      child: bar,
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
