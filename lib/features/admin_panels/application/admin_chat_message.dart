import '../../chat/domain/file_attachment.dart';
import '../../chat/domain/message.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_models.dart';

/// The chat-shaped [Message] of one Admin Talk file, so the normal chat's FileCard and VideoCard can draw it.
/// [caption] is the Talk line that names a phone-sent file; its `caption` field is shown under the card, or null.
Message adminChatMessage(
  AdminFileEntry entry, {
  AdminMessage? caption,
  bool photo = false,
}) {
  final meta = entry.pointer?.meta ?? entry.meta;
  final mime =
      _mimeOfMedia(meta?.media) ??
      entry.pointer?.mime ??
      _mimeOfName(entry.name);
  final isVideo = mime.startsWith('video/');

  return Message(
    id: entry.id,
    conversationId: entry.conv ?? '',
    senderId: entry.dir == AdminFileDir.up ? 'owner' : 'manager',
    body: meta?.caption ?? caption?.caption ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(entry.at),
    sending: entry.state == AdminFileState.sending,
    // [photo]: the chat's photo card asks by this id, also once the file is here.
    attachmentPath:
        entry.dir == AdminFileDir.down && (photo || entry.localPath == null)
        ? entry.id
        : null,
    file: AttachedFile(
      name: entry.name,
      mime: mime,
      size: entry.size,
      durationMs: isVideo ? (meta?.durationMs ?? 0) : null,
    ),
  );
}

String? _mimeOfMedia(String? media) => switch (media) {
  'video' => 'video/mp4',
  'image' => 'image/jpeg',
  'audio' => 'audio/mpeg',
  'file' => 'application/octet-stream',
  _ => null,
};

// shortcut: pointers from before the media fields have no media; the mime is then the pointer's, else guessed from the name.
String _mimeOfName(String name) {
  final ext = name.split('.').last.toLowerCase();
  if (const {'mp4', 'm4v', 'mov', 'webm', 'mkv', '3gp'}.contains(ext)) {
    return 'video/mp4';
  }
  if (const {'jpg', 'jpeg', 'png', 'gif', 'webp'}.contains(ext)) {
    return 'image/jpeg';
  }
  return 'application/octet-stream';
}
