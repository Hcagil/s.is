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
  final _approving = <String>{};

  // No watch of the panels provider: that one must be disposed when the screen
  // is left. The bar ends the notice itself when its page goes (lock, wipe).
  @override
  AdminMockNotice? build() => null;

  bool get _ready => ref.read(adminPanelsProvider).gate == AdminGate.ready;

  /// Kept here, not in the page: an approval on its way outlives the page.
  /// False when [entryId] is already being approved.
  bool startApprove(String entryId) => _approving.add(entryId);

  void endApprove(String entryId) => _approving.remove(entryId);

  /// Shows the approved notice for this entry (ignored unless the app is ready).
  void approved(String entryId) {
    if (!ref.mounted || !_ready) return;
    state = AdminMockNotice(AdminMockNoticeKind.approved, entryId);
  }

  /// Clears the notice only if it is still the same one.
  void dismiss(AdminMockNotice notice) {
    if (ref.mounted && identical(state, notice)) state = null;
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
      final line = adminMockTakeBackText(entry.mock!, entry.version);
      final answerId = panels.newAnswerId();
      final failure = await panels.sendTalk(
        line,
        conv: entry.conv,
        answerId: answerId,
      );
      // Still waiting on the phone: nothing is taken back yet, the chat shows the line.
      if (failure == null && panels.talkWaits(line, entry.conv)) return;
      if (failure == null) {
        if (ref.mounted) {
          dashboard = ref.read(adminPanelsProvider).snapshot.dashboard;
        }
        await files.markTakenBack(
          entryId,
          listed: adminMockUpTo(entry, dashboard?.mockApproved ?? const {}),
        );
      }
      if (failure != null) {
        _show(AdminMockNoticeKind.failed, entryId);
      } else {
        panels.onAnswered(answerId, (taken) {
          _show(
            taken ? AdminMockNoticeKind.takenBack : AdminMockNoticeKind.failed,
            entryId,
          );
        });
      }
    } finally {
      _sending.remove(entryId);
    }
  }

  void _show(AdminMockNoticeKind kind, String entryId) {
    if (!ref.mounted || !_ready) return;
    state = AdminMockNotice(kind, entryId);
  }
}
