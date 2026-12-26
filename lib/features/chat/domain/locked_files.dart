import 'dart:typed_data';

import '../../../core/failure.dart';
import 'attachment_ref.dart';

/// Locks and opens the files of a private chat with the message's own key (Rust: chat_file_crypto). A wrong key, a changed, cut or swapped file is an exception, never a part of the content.
abstract interface class ChatFileCrypto {
  /// [path] is the storage path: its ending says which file of the message it is, and that is locked in too, so the server cannot serve one as another.
  Future<Uint8List> lock(AttachmentRef ref, Uint8List plain);
  Future<Uint8List> open(AttachmentRef ref, Uint8List sealed);
  Future<void> lockFile(AttachmentRef ref, String input, String output);

  /// On an exception there is no [output].
  Future<void> openFile(AttachmentRef ref, String input, String output);
}

/// The file of a message about to be sent locked.
sealed class LockedFile {
  const LockedFile();
}

/// A photo; its small copy and notification picture are made from it.
final class LockedPhoto extends LockedFile {
  const LockedPhoto(this.bytes);
  final Uint8List bytes;
}

/// The picture of the sticker [id], still to be read (see LockedSender).
final class LockedSticker extends LockedFile {
  const LockedSticker(this.id);
  final String id;
}

/// A sticker's picture: stored alone.
final class LockedPicture extends LockedFile {
  const LockedPicture(this.bytes);
  final Uint8List bytes;
}

/// A video, voice note or document on this phone at [path], a video with its [coverPath].
final class LockedDocument extends LockedFile {
  const LockedDocument(this.path, {this.coverPath, this.cover});
  final String path;
  final String? coverPath;

  /// The cover itself, for a video sent on.
  final Uint8List? cover;
}

/// Locks a message's file on this phone and stores only the locked bytes. Never throws.
abstract interface class LockedFileRepository {
  /// Stores [file] at [ref] (whose key it is locked with). A file already there from an earlier try of the same send is success: it opens with the same key.
  Future<Result<void>> upload(
    AttachmentRef ref,
    LockedFile file, {
    void Function(double fraction)? onProgress,
  });
}
