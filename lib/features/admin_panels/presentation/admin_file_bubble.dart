import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/delivery_tick.dart';
import '../../../app/theme.dart';
import '../../chat/domain/delivery.dart';
import '../../chat/domain/message.dart';
import '../../chat/presentation/file_card.dart';
import '../../chat/presentation/video_card.dart';
import '../application/admin_chat_message.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_models.dart';
import 'admin_file_flow.dart';

/// One Admin Talk file drawn with the normal chat's FileCard or VideoCard.
/// Needs the ProviderScope of adminChatOverrides() above it.
class AdminFileBubble extends ConsumerWidget {
  const AdminFileBubble({
    super.key,
    required this.entry,
    this.caption,
    this.at,
  });

  final AdminFileEntry entry;
  final AdminMessage? caption;

  /// The item's time (the message's), else the file's own.
  final DateTime? at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = SisBrand.of(context);
    final mine = entry.dir == AdminFileDir.up;
    final bg = mine ? (t.mine ?? t.brand) : t.theirs;
    final fg = mine ? t.onMine : t.onTheirs;
    final m = adminChatMessage(entry, caption: caption);
    final timeStyle = TextStyle(fontSize: 11, color: fg.withValues(alpha: 0.7));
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
                color: timeStyle.color,
                size: 14,
              ),
            ],
          )
        : clock;

    final card = m.file!.isVideo
        ? VideoCard(
            message: m,
            radius: 6,
            boxless: false,
            time: time,
            canCancel: false,
          )
        : FileCard(message: m, ink: fg, accent: fg, time: time);

    final inner = m.body.isNotEmpty
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              card,
              const SizedBox(height: 6),
              Text(m.body, style: TextStyle(color: fg)),
            ],
          )
        : card;

    // Own files too: our viewer for pictures, never the card's own phone-app tap.
    final path = entry.localPath ?? (mine ? entry.srcPath : null);
    final canOpen = mine
        ? path != null
        : entry.state == AdminFileState.ready && path != null;
    final body = InkWell(
      onTap: canOpen ? () => openAdminFile(context, ref, entry, path) : null,
      onLongPress: () => holdAdminFile(context, ref, entry),
      // The card has its own tap; ours must win.
      child: IgnorePointer(child: inner),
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
          borderRadius: BorderRadius.circular(16),
        ),
        child: body,
      ),
    );
  }
}
