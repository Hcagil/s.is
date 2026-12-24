import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/admin_marks.dart';
import '../domain/admin_mock_approval.dart';
import 'admin_files_controller.dart';
import 'admin_panels_controller.dart';
import 'admin_panels_state.dart';

/// What the owner sees after a mock approval or take-back: the approval, the take-back, or a failed take-back.
enum AdminMockNoticeKind { approved, takenBack, failed }

/// A notice about one mock entry. Compare by identity (no ==), so build it without const at call sites.
class AdminMockNotice {
  const AdminMockNotice(this.kind, this.entryId);

  final AdminMockNoticeKind kind;
  final String entryId;
}

final adminMockUndoProvider = NotifierProvider<AdminMockUndo, AdminMockNotice?>(
  AdminMockUndo.new,
);

/// Holds the current mock notice (the 6 second "Undo" after an approval, and the take-back result).
class AdminMockUndo extends Notifier<AdminMockNotice?> {
  final _sending = <String>{};

  @override
  AdminMockNotice? build() {
    // A lock, a wipe or a new link ends the notice.
    ref.watch(adminPanelsProvider.select((s) => s.gate));
    return null;
  }

  bool get _ready => ref.read(adminPanelsProvider).gate == AdminGate.ready;

  /// Shows the approved notice for this entry (ignored unless the app is ready).
  void approved(String entryId) {
    if (!_ready) return;
    state = AdminMockNotice(AdminMockNoticeKind.approved, entryId);
  }

  /// Clears the notice only if it is still the same one.
  void dismiss(AdminMockNotice notice) {
    if (identical(state, notice)) state = null;
  }

  /// Clears the notice.
  void clear() {
    state = null;
  }

  /// Sends the take-back text for an approved mock to its chat, then marks the entry as taken back.
  Future<void> takeBack(String entryId) async {
    final entry = ref
        .read(adminFilesProvider)
        .where((e) => e.id == entryId)
        .firstOrNull;
    if (entry == null || entry.conv == null || entry.mock == null) return;

    var dashboard = ref.read(adminPanelsProvider).snapshot.dashboard;
    if (!adminMockIsApproved(
          entry,
          dashboard?.mockApproved ?? const {},
          dashboard?.mockShipping ?? const {},
        ) ||
        adminMockIsShipping(entry, dashboard?.mockShipping ?? const {}) ||
        !_sending.add(entryId)) {
      return;
    }

    final panels = ref.read(adminPanelsProvider.notifier);
    final files = ref.read(adminFilesProvider.notifier);
    state = null;
    try {
      final failure = await panels.sendTalk(
        adminMockTakeBackText(entry.mock!, entry.version),
        conv: entry.conv,
      );
      if (failure == null) {
        dashboard = ref.read(adminPanelsProvider).snapshot.dashboard;
        await files.markTakenBack(
          entryId,
          listed: adminMockUpTo(entry, dashboard?.mockApproved ?? const {}),
        );
      }
      if (ref.mounted && _ready) {
        state = AdminMockNotice(
          failure == null
              ? AdminMockNoticeKind.takenBack
              : AdminMockNoticeKind.failed,
          entryId,
        );
      }
    } finally {
      _sending.remove(entryId);
    }
  }
}
