import '../../chat/domain/file_attachment.dart';
import '../../chat/domain/message.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_models.dart';

/// The chat-shaped [Message] of one Admin Talk file, so the normal chat's FileCard and VideoCard can draw it.
/// [caption] is the Talk message carrying the caption text, or null.
Message adminChatMessage(AdminFileEntry entry, {AdminMessage? caption}) {
  final mime = entry.pointer?.mime ?? _mimeOfName(entry.name);
  final isVideo = mime.startsWith('video/');

  return Message(
    id: entry.id,
    conversationId: entry.conv ?? '',
    senderId: entry.dir == AdminFileDir.up ? 'owner' : 'manager',
    body: caption?.text ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(entry.at),
    sending: entry.state == AdminFileState.sending,
    attachmentPath: entry.dir == AdminFileDir.down && entry.localPath == null
        ? entry.id
        : null,
    file: AttachedFile(
      name: entry.name,
      mime: mime,
      size: entry.size,
      durationMs: isVideo ? 0 : null,
    ),
  );
}

// shortcut: the entry keeps no mime after receive, guessed from the name, upgrade when S2 adds media fields.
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
