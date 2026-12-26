import 'dart:typed_data';

/// An image the member chose, before it is uploaded.
final class PickedImage {
  const PickedImage({
    required this.bytes,
    required this.contentType,
    required this.extension,
    this.preview,
    this.photoGroup,
    this.id,
    this.forwarded = false,
  });

  final Uint8List bytes;
  final String contentType;

  /// Without the dot, e.g. `jpg`.
  final String extension;

  /// A tiny version (about 24 px wide), sent with the message so a receiver
  /// sees a blurred preview at once. Null when one could not be made.
  final Uint8List? preview;

  /// Shared by the photos picked together and sent as one album (see Message.photoGroup); null for a single photo.
  final String? photoGroup;

  /// The id of the message that will carry this photo, made by the sender so a retried send stores one message, never two; null = the server makes one.
  final String? id;

  /// A copy of a photo from another conversation.
  final bool forwarded;

  /// A copy of this image tied to the album [group].
  PickedImage inGroup(String group) => PickedImage(
    bytes: bytes,
    contentType: contentType,
    extension: extension,
    preview: preview,
    photoGroup: group,
    id: id,
    forwarded: forwarded,
  );
}

/// Photos already on this phone, keyed by storage path, so a photo is
/// downloaded once rather than on every look. The signed URL changes each
/// time; the path does not.
abstract interface class AttachmentCache {
  /// The cached bytes for [path], or null when it is not here.
  Future<Uint8List?> read(String path);

  Future<void> write(String path, Uint8List bytes);

  /// Forgets one photo: it was deleted for everyone.
  Future<void> remove(String path);

  /// Forgets every cached photo: called on sign-out, so the next account on
  /// this phone does not inherit the last one's photos.
  Future<void> clear();
}
