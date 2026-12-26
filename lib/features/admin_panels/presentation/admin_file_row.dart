import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/new_theme.dart';
import '../../../app/loading.dart';
import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../app/tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/file_attachment.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import 'admin_file_bubble.dart' show adminPhoto, AdminFileBubble;
import 'admin_file_flow.dart';

/// One file row of an admin panel: name, size and a state icon (no words: states are icons).
/// Tap: opens a received file, or retries a failed one.
class AdminFileRow extends ConsumerWidget {
  const AdminFileRow({super.key, required this.entry});
  final AdminFileEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A photo that was not sent stays the sent card: same width, its caption.
    if (entry.dir == AdminFileDir.up &&
        entry.state == AdminFileState.failed &&
        adminPhoto(entry, entry.srcPath, ref) != null) {
      return AdminFileBubble(entry: entry);
    }
    final t = SisBrand.of(context);
    final mine = entry.dir == AdminFileDir.up;
    final bg = mine ? (t.mine ?? t.brand) : t.theirs;
    final fg = mine ? t.onMine : t.onTheirs;
    final l = AppLocalizations.of(context);

    // A received file that is not here yet: waiting for the direct way, or gone.
    final waits =
        !mine &&
        entry.state == AdminFileState.failed &&
        !entry.gone &&
        entry.waits &&
        ref.watch(
          adminPanelsProvider.select((s) => s.conn != AdminConn.direct),
        );

    final type = fileTypeLabel(entry.name);
    final size = fileSizeLabel(entry.size);
    final showText = entry.name.isNotEmpty;

    final status = switch (entry.state) {
      AdminFileState.sending => l.adminAnswerSending,
      AdminFileState.sent => l.deliverySent,
      AdminFileState.failed =>
        mine
            ? l.adminTalkFileNotSent
            : entry.gone
            ? l.adminTalkFileGone
            : waits
            ? l.adminTalkFileWaits
            : l.adminTalkFileDownloadFailed,
      AdminFileState.receiving => l.adminTalkFileDownloading,
      AdminFileState.ready => l.adminTalkFileTapToOpen,
      AdminFileState.expired => l.adminTalkFileExpired,
      // Replaced mocks are shown by AdminMockRow, never here.
      AdminFileState.replaced => l.adminTalkFileExpired,
      AdminFileState.updateNeeded => l.adminTalkFileUpdateNeeded,
    };

    Widget leading;
    switch (entry.state) {
      case AdminFileState.sending:
      case AdminFileState.receiving:
        leading = SizedBox(
          width: 44,
          height: 44,
          child: SisProgressRing(
            value: (entry.progress == null || entry.progress == 0)
                ? null
                : entry.progress,
            color: fg,
          ),
        );
      case AdminFileState.failed:
        leading = SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            entry.gone
                ? Icons.hourglass_disabled_rounded
                // The try-again arrow only after a failure, not while it waits.
                : waits
                ? Icons.schedule_rounded
                : Icons.refresh_rounded,
            color: fg,
          ),
        );
      case AdminFileState.expired:
      case AdminFileState.replaced:
        leading = SizedBox(
          width: 44,
          height: 44,
          child: Icon(Icons.hourglass_disabled_rounded, color: fg),
        );
      case AdminFileState.updateNeeded:
        leading = SizedBox(
          width: 44,
          height: 44,
          child: Icon(Icons.system_update_alt_rounded, color: fg),
        );
      case AdminFileState.ready:
      case AdminFileState.sent:
        leading = SizedBox(
          width: 44,
          height: 44,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(SisSizes.radiusInput),
            ),
            child: Text(
              type.length > 3 ? type.substring(0, 3) : type,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg),
            ),
          ),
        );
    }

    Future<void> onTap() async {
      if (entry.state == AdminFileState.ready && entry.localPath != null) {
        await openAdminFile(context, ref, entry, entry.localPath!);
      } else if (entry.gone || waits) {
        showSisNoticeOn(
          Overlay.of(context, rootOverlay: true),
          entry.gone ? l.adminMockFileGone : l.adminTalkFileWaitsTap,
          // No tick: nothing was done.
          isError: true,
          keep: sisKeepLook(context),
        );
      } else if (entry.state == AdminFileState.failed) {
        await retryAdminFile(context, ref, entry.id);
      }
    }

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: ValueKey('admin-file-${entry.id}'),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: 0.78 * MediaQuery.sizeOf(context).width,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(SisSizes.radiusCard),
        ),
        child: Semantics(
          label: entry.name.isEmpty ? status : '${entry.name}, $status',
          button: true,
          excludeSemantics: true,
          onTap: onTap,
          onLongPress: () => holdAdminFile(context, ref, entry),
          child: InkWell(
            onTap: onTap,
            onLongPress: () => holdAdminFile(context, ref, entry),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                if (showText)
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          entry.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(color: fg),
                        ),
                        Text(
                          '$size · $type',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: fg.withValues(alpha: 0.7)),
                        ),
                        Text(
                          status,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: fg.withValues(alpha: 0.7)),
                        ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: Text(status, style: TextStyle(color: fg)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
