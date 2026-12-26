import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/delivery_tick.dart';
import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../app/tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/delivery.dart';
import '../../chat/domain/message.dart';
import '../../chat/presentation/file_card.dart';
import '../../chat/presentation/message_screen.dart' show ChatReceivedPhoto;
import '../../chat/presentation/video_card.dart';
import '../application/admin_chat_message.dart';
import '../application/admin_chat_overrides.dart';
import '../domain/admin_id_links.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_models.dart';
import '../domain/admin_plain_title.dart';
import 'admin_cut_name.dart';
import 'admin_id_link_open.dart';
import 'admin_file_flow.dart';
import 'admin_photo_viewer.dart';

/// Preview only: the sent photos by their fake path.
final previewPhotos = <String, Uint8List>{};

/// The picture of an own Talk photo kept on this phone, or null (not an image,
/// or no file). The box is the chat's: the photo's shape when known.
Widget? adminPhoto(AdminFileEntry entry, String? path, WidgetRef ref) {
  if (path == null) return null;
  if (!adminChatMessage(entry).file!.mime.startsWith('image/')) return null;
  // Preview only: the web build has no files.
  final bytes = previewPhotos[path];
  if (bytes == null && !File(path).existsSync()) return null;
  final meta = entry.pointer?.meta ?? entry.meta;
  final w = meta?.w;
  final h = meta?.h;
  if (adminPictureTooBig(w, h)) return null;
  // Unknown size: the header is read before anything is decoded; until then a
  // calm box of the same height as the picture's.
  final fits = w != null && h != null || bytes != null
      ? true
      : ref.watch(adminPictureFitsProvider(path)).value;
  if (fits == false) return null;
  final image = fits == null
      ? const ColoredBox(color: Color(0x14000000))
      : bytes != null
      ? Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true)
      : Image.file(
          File(path),
          key: ValueKey('admin-photo-${entry.id}'),
          fit: BoxFit.cover,
          cacheWidth: 560,
          gaplessPlayback: true,
        );
  return ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260, maxWidth: 280),
      child: w != null && h != null
          ? AspectRatio(aspectRatio: w / h, child: image)
          : SizedBox(width: 240, height: 240, child: image),
    ),
  );
}

/// One Admin Talk file drawn with the normal chat's FileCard or VideoCard.
/// Needs the ProviderScope of adminChatOverrides() above it.
class AdminFileBubble extends ConsumerWidget {
  const AdminFileBubble({
    super.key,
    required this.entry,
    this.caption,
    this.at,
    this.linkable = const {},
    this.captionAbove = false,
  });

  final AdminFileEntry entry;
  final AdminMessage? caption;

  /// Ids a caption may link.
  final Set<String> linkable;

  /// The item's time (the message's), else the file's own.
  final DateTime? at;

  /// The words stand in the message right above: not again under the card.
  final bool captionAbove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SisBrand.of(context);
    final mine = entry.dir == AdminFileDir.up;
    final failed = mine && entry.state == AdminFileState.failed;
    final bg = mine ? (t.mine ?? t.brand) : t.theirs;
    final fg = mine ? t.onMine : t.onTheirs;
    final m = adminChatMessage(entry, caption: caption);
    final timeStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: fg.withValues(alpha: 0.7));
    final words = captionAbove ? '' : m.body;
    final clock = Text(clockTime(at ?? m.createdAt), style: timeStyle);
    // Like the normal chat: the pending tick while our file goes up.
    final time = mine && entry.state == AdminFileState.sending
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              clock,
              const SizedBox(width: 4),
              DeliveryTick(
                key: ValueKey('tick-${entry.id}'),
                delivery: Delivery.pending,
                color: timeStyle?.color,
                size: 14,
              ),
            ],
          )
        : clock;

    // Own files too: our viewer for pictures, never the card's own phone-app tap.
    final path = entry.localPath ?? (mine ? entry.srcPath : null);
    // An own photo that came back from the computer carries the owner's line.
    final photo = mine || caption != null ? adminPhoto(entry, path, ref) : null;
    final meta = entry.pointer?.meta ?? entry.meta;
    // A photo from the computer: the chat's own card, unless its bytes cannot be drawn.
    final received =
        photo == null &&
        entry.isReceivedPhoto &&
        !ref.watch(adminBrokenPhotosProvider).contains(entry.id) &&
        (entry.state == AdminFileState.receiving ||
            entry.state == AdminFileState.failed ||
            (entry.state == AdminFileState.ready &&
                path != null &&
                File(path).existsSync()));

    final card = received
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              ChatReceivedPhoto(
                adminChatMessage(entry, caption: caption, photo: true),
                shape: Size(meta!.w!.toDouble(), meta.h!.toDouble()),
                onBroken: () {
                  final broken = ref.read(adminBrokenPhotosProvider.notifier);
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => broken.add(entry.id),
                  );
                },
              ),
              const SizedBox(height: 4),
              time,
            ],
          )
        : photo != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              failed
                  ? Stack(
                      children: [
                        photo,
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            color: const Color(0x99000000),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.refresh_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    AppLocalizations.of(context)
                                        .adminTalkFileNotSent,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(color: Colors.white),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    )
                  : photo,
              const SizedBox(height: 4),
              time,
            ],
          )
        : m.file!.isVideo
        ? VideoCard(
            message: m,
            radius: 6,
            boxless: false,
            time: time,
            canCancel: false,
          )
        : FileCard(
            message: m,
            ink: fg,
            accent: fg,
            time: time,
            nameStyle: Theme.of(context).textTheme.bodyLarge,
            noteStyle: Theme.of(context).textTheme.bodySmall,
          );

    final plain = linkifyAdminIds(words);
    final linked = mine ? plain : linkifyAdminIds(words, linkable);
    final hasLink = linked != plain;
    final inner = words.isNotEmpty && !hasLink
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              card,
              const SizedBox(height: 6),
              Text(plain, style: TextStyle(color: fg)),
            ],
          )
        : card;

    final canOpen = mine
        ? path != null
        : entry.state == AdminFileState.ready && path != null;
    final body = InkWell(
      onTap: received
          ? switch (entry.state) {
              AdminFileState.failed => () => retryAdminFile(
                context,
                ref,
                entry.id,
              ),
              AdminFileState.ready => () => showAdminPhoto(context, path!),
              // Still on its way: nothing to do yet.
              _ => null,
            }
          : failed
          ? () => retryAdminFile(context, ref, entry.id)
          : canOpen
          ? () => openAdminFile(context, ref, entry, path)
          : null,
      onLongPress: () => holdAdminFile(context, ref, entry),
      // The card has its own tap; ours must win.
      child: IgnorePointer(child: inner),
    );

    final content = !hasLink
        ? body
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              body,
              const SizedBox(height: 6),
              SisMarkdown(
                linked,
                color: fg,
                keepBreaks: true,
                onOtherLink: (id) => openAdminIdLink(context, ref, id),
              ),
            ],
          );

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: ValueKey('admin-file-bubble-${entry.id}'),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(SisSizes.radiusCard),
        ),
        child: switch (entry.meta?.about ?? caption?.about) {
          final about? when mine => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AdminAboutLine(about, color: fg),
              content,
            ],
          ),
          _ => content,
        },
      ),
    );
  }
}

/// The small "About Mock-M-00005 Name" line above a sent bubble.
class AdminAboutLine extends StatelessWidget {
  const AdminAboutLine(this.about, {super.key, required this.color});

  final AdminMockAbout about;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AdminCutName(
      l.adminTalkAboutLine(
        l.adminMockLabel(adminMockNumber(about.mock)),
        adminPlainTitle(about.name),
      ),
      name: adminPlainTitle(about.name),
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: color.withValues(alpha: SisTokens.timeOpacity)),
    );
  }
}
