/// Names a stored file of a message inside the app: its storage [path], and for a locked file the [key] that opens it (base64, 32 bytes).
///
/// Everything above the repositories passes the joined text form around as one opaque name (Message.attachmentPath). Only a repository takes it apart: the server and its links get [path] alone.
final class AttachmentRef {
  const AttachmentRef(this.path, [this.key]);

  /// Takes the text form apart. A storage path never holds the mark itself (the server checks a locked file's path character by character), so a plain path is returned as it is.
  factory AttachmentRef.parse(String text) {
    final at = text.indexOf(_mark);
    if (at < 0) return AttachmentRef(text);
    final key = text.substring(at + _mark.length);
    return AttachmentRef(text.substring(0, at), isKey(key) ? key : null);
  }

  static const _mark = '#k=';
  static final _key = RegExp(r'^[A-Za-z0-9+/]{43}=$');

  /// Whether [text] is base64 of 32 bytes.
  static bool isKey(String text) => _key.hasMatch(text);

  /// Where the locked file of message [id] of the chat [conversationId] is stored: it tells nothing about the file.
  static String pathOf(String conversationId, String id) =>
      '$conversationId/$id.bin';

  /// The picture stored next to it: `.s` the small copy of a photo, `.t` the notification picture and a video's cover.
  AttachmentRef beside(String suffix) => AttachmentRef('$path$suffix', key);

  final String path;
  final String? key;

  @override
  String toString() => key == null ? path : '$path$_mark$key';
}
