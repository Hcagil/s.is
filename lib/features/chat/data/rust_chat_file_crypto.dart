import 'dart:convert';
import 'dart:typed_data';

import '../../../data/crypto/rust/api/chat_file_crypto.dart';
import '../../../data/crypto/rust_ready.dart';
import '../domain/attachment_ref.dart';
import '../domain/locked_files.dart';

/// [ChatFileCrypto] over the Rust library.
final class RustChatFileCrypto implements ChatFileCrypto {
  const RustChatFileCrypto();

  static ChatFilePart _part(String path) => path.endsWith('.s')
      ? ChatFilePart.small
      : path.endsWith('.t')
      ? ChatFilePart.notice
      : ChatFilePart.main;

  static Uint8List _key(AttachmentRef ref) => base64Decode(ref.key!);

  @override
  Future<Uint8List> lock(AttachmentRef ref, Uint8List plain) async {
    await ensureRustLib();
    return chatFileLock(key: _key(ref), part_: _part(ref.path), plain: plain);
  }

  @override
  Future<Uint8List> open(AttachmentRef ref, Uint8List sealed) async {
    await ensureRustLib();
    return chatFileOpen(key: _key(ref), part_: _part(ref.path), sealed: sealed);
  }

  @override
  Future<void> lockFile(AttachmentRef ref, String input, String output) async {
    await ensureRustLib();
    await chatFileLockPath(
      key: _key(ref),
      part_: _part(ref.path),
      input: input,
      output: output,
    );
  }

  @override
  Future<void> openFile(AttachmentRef ref, String input, String output) async {
    await ensureRustLib();
    await chatFileOpenPath(
      key: _key(ref),
      part_: _part(ref.path),
      input: input,
      output: output,
    );
  }
}
