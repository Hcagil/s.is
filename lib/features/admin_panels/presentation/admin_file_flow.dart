import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/new_theme.dart';
import '../../../app/notice.dart';
import '../../../core/failure.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/domain/file_attachment.dart';
import '../../chat/presentation/video_player_page.dart';
import '../application/admin_files_controller.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_file_entry.dart';
import '../application/admin_chat_message.dart';
import 'admin_english.dart';
import 'admin_file_menu.dart';
import 'admin_photo_viewer.dart';
import 'admin_text_viewer.dart';

/// Retry of a failed row. A video that turns out too big says so like the first send, though its row is gone by then.
Future<void> retryAdminFile(
  BuildContext context,
  WidgetRef ref,
  String id,
) async {
  final l = AppLocalizations.of(context);
  final overlay = Overlay.of(context, rootOverlay: true);
  final keep = sisKeepLook(context);
  final failure = await ref.read(adminFilesProvider.notifier).retry(id);
  if (failure is VideoTooBigFailure && overlay.mounted) {
    showSisNoticeOn(
      overlay,
      l.adminTalkFileTooBig(1),
      isError: true,
      keep: keep,
    );
  }
}

/// Tap on a received file that is on this phone: .txt and .md open in our own viewer, everything else in a phone app.
Future<void> openAdminFile(
  BuildContext context,
  WidgetRef ref,
  AdminFileEntry entry,
  String path,
) async {
  final l = AppLocalizations.of(context);
  final type = fileTypeLabel(entry.name);
  if (type == 'TXT' || type == 'MD') {
    final text = await ref.read(adminFileActionsProvider).readText(path);
    if (!context.mounted) return;
    if (text == null) {
      showSisNotice(context, l.adminTalkFileOpenFailed, isError: true);
      return;
    }
    await showAdminTextViewer(
      context,
      name: entry.name,
      text: text,
      markdown: type == 'MD',
    );
  } else if (adminChatMessage(entry).file!.mime.startsWith('image/')) {
    // Our own picture viewer (card R-160), not a phone app. A picture too big
    // to decode gets the share and save sheet instead.
    final fits = await adminPictureFits(path);
    if (!context.mounted) return;
    if (fits) {
      await showAdminPhoto(context, path);
    } else {
      await holdAdminFile(context, ref, entry);
    }
  } else if (adminChatMessage(entry).file!.mime.startsWith('video/')) {
    // The chat's own player, not a phone app (card R-160).
    await openVideoPlayer(context, path, wrap: adminEnglish);
  } else {
    final ok = await ref.read(deviceFilesProvider).open(path);
    if (!ok && context.mounted) {
      showSisNotice(context, l.adminTalkFileNoApp, isError: true);
    }
  }
}

/// Press and hold on a received file card: our own menu, then share or save. A file not on this phone yet is downloaded first.
Future<void> holdAdminFile(
  BuildContext context,
  WidgetRef ref,
  AdminFileEntry entry,
) async {
  final canKeep =
      entry.dir == AdminFileDir.down &&
      ((entry.state == AdminFileState.ready && entry.localPath != null) ||
          entry.pointer != null);
  if (!canKeep) return;
  final l = AppLocalizations.of(context);
  final choice = await showAdminFileMenu(context);
  if (choice == null) return;
  final path = await ref
      .read(adminFilesProvider.notifier)
      .localPathFor(entry.id);
  // The card may be gone while the file came in: ref must not be read then.
  if (path == null || !context.mounted) return;
  final actions = ref.read(adminFileActionsProvider);
  switch (choice) {
    case AdminFileChoice.share:
      {
        await actions.share(path);
      }
    case AdminFileChoice.save:
      {
        final ok = await actions.saveToDownloads(path, entry.name);
        if (!context.mounted) return;
        showSisNotice(
          context,
          ok ? l.adminTalkFileSaved : l.adminTalkFileSaveFailed,
          isError: !ok,
        );
      }
  }
}
