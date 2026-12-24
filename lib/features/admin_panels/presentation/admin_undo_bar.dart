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

    // With big letters a word would be cut beside the buttons: they go under it.
    final room =
        MediaQuery.sizeOf(context).width *
        14 /
        MediaQuery.textScalerOf(context).scale(14);
    final under = switch (n.kind) {
      AdminMockNoticeKind.approved => room < 170,
      AdminMockNoticeKind.takenBack => false,
      AdminMockNoticeKind.failed => room < 300,
    };
    final words = Text(message, style: TextStyle(color: t.text, fontSize: 14));
    final buttons = <Widget>[
      if (label != null) ...[
        TextButton(
          key: buttonKey,
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: VisualDensity.standard,
          ),
          onPressed: () => _undo.takeBack(n.entryId),
          child: Text(
            label,
            style: TextStyle(color: t.brand, fontWeight: FontWeight.w700),
          ),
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
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              key: const ValueKey('admin-mock-undo-bar'),
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.only(left: 16, right: 4),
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
