import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../domain/attachment.dart';
import '../domain/attachment_ref.dart';
import '../domain/file_attachment.dart';
import '../domain/locked_files.dart';
import '../domain/message.dart';
import '../domain/message_envelope.dart';
import '../domain/message_store.dart';
import '../domain/send_queue_store.dart';
import '../domain/sticker.dart';
import '../../auth/application/session_controller.dart';
import 'chat_controllers.dart';
import 'text_locker.dart';

/// Stores locked files; null until main wires it: a message with a file is then refused in a private chat, never sent readable.
final lockedFileRepositoryProvider = Provider<LockedFileRepository?>(
  (_) => null,
);

/// Makes a photo's blurred preview small enough to travel in a locked message whose notification still has room for its words and picture; null when it cannot be made. Main wires the real one.
final lockedPreviewProvider =
    Provider<Future<Uint8List?> Function(Uint8List preview)>(
      (_) =>
          (preview) async => preview,
    );

/// The one way anything but a text leaves the phone for a private chat. See [LockedSender.send].
final lockedSenderProvider = Provider<LockedSender>(LockedSender.new);

/// A new key for one message's files: 32 random bytes, base64.
String newFileKey() {
  final random = Random.secure();
  return base64Encode([for (var i = 0; i < 32; i++) random.nextInt(256)]);
}

class LockedSender {
  LockedSender(this._ref);

  final Ref _ref;

  /// False: [send] would answer null whatever the message is, so nothing has to be made ready for it.
  Future<Result<bool>> mayLock(String conversationId) async =>
      _ref.read(encryptedMessageRepositoryProvider) == null
      ? const Ok(false)
      : await _ref.read(textLockerProvider).mayLock(conversationId);

  /// Sends [message] (its own id, no attachmentPath) with its [file] locked. Null: this chat is not a private one, and the caller sends it the ordinary way. Err: nothing readable left the phone and nothing may be sent another way.
  ///
  /// [fileOf] is a message sent on: its file is read on this phone. It is locked before the file goes up, so a refusal costs no upload. [fileKey] is the key an earlier try used (a retry finds the same file on the server); [queued] keeps the locked message on the queue's own row, so a retry sends the same bytes; [kept] is one an earlier try got through [onLocked], for a queue without a row.
  Future<Result<Message>?> send(
    Message message, {
    LockedFile? file,
    Message? fileOf,
    String? fileKey,
    bool queued = false,
    QueuedCiphertext? kept,
    void Function(QueuedCiphertext locked)? onLocked,
    void Function(double fraction)? onProgress,
  }) async {
    final messages = _ref.read(encryptedMessageRepositoryProvider);
    final files = _ref.read(lockedFileRepositoryProvider);
    if (messages == null) return null;
    // Whether there is a file is known before it is read; reading waits until the chat turned out private.
    final hasFile =
        file != null ||
        (fileOf != null &&
            (fileOf.attachmentPath != null ||
                (fileOf.stickerId != null &&
                    stickerFile(fileOf.stickerId!) != null)));
    final at = !hasFile
        ? null
        : AttachmentRef(
            AttachmentRef.pathOf(message.conversationId, message.id),
            fileKey ?? newFileKey(),
          );
    final preview = message.attachmentPreview;
    final small = preview == null
        ? null
        : await _ref.read(lockedPreviewProvider)(preview);
    final content = LockedContent.of(message.withAttachment(at?.toString()))
        .withPreview(small);
    Future<Result<QueuedCiphertext?>> seal([
      GroupKeysStaleFailure? after,
    ]) async {
      final sealed = await _ref
          .read(textLockerProvider)
          .lockContent(
            conversationId: message.conversationId,
            messageId: message.id,
            content: content,
            queued: queued,
            kept: kept,
            after: after,
          );
      if (sealed case Ok(:final value?)) onLocked?.call(value);
      return sealed;
    }

    final lock = await seal();
    final QueuedCiphertext sealed;
    switch (lock) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        return null;
      case Ok(:final value?):
        sealed = value;
    }
    if (hasFile) {
      if (files == null) return const Err(DeniedFailure());
      LockedFile ready;
      if (file != null) {
        ready = file;
      } else {
        switch (await _fileOf(fileOf!)) {
          case Err(:final failure):
            return Err(failure);
          case Ok(:final value):
            ready = value;
        }
      }
      if (ready case LockedSticker(:final id)) {
        try {
          ready = LockedPicture(
            await _ref.read(stickerImageProvider(id).future),
          );
        } on Failure catch (failure) {
          return Err(failure);
        }
      }
      final stored = await files.upload(at!, ready, onProgress: onProgress);
      if (stored case Err(:final failure)) return Err(failure);
    }
    if (message.albumId case final album? when message.albumCard) {
      // The locked card does not name its album: it is opened to this chat first.
      final opened = await _ref
          .read(stickerRepositoryProvider)
          .openAlbumTo(message.conversationId, album);
      if (opened case Err(:final failure)) return Err(failure);
    }
    final sent = await sendWithFreshKeys(
      sealed,
      send: (locked) => messages.send(
        id: message.id,
        conversationId: message.conversationId,
        ciphertext: locked.ciphertext,
        olmType: locked.olmType,
        earlier: locked.earlier,
        replyTo: message.replyTo,
        forwarded: message.forwarded,
        attachmentPath: at?.path,
      ),
      again: seal,
    );
    return switch (sent) {
      Ok(:final value) => Ok(
        content.on(value).withLocalImage(message.localImage),
      ),
      Err(:final failure) => Err(failure),
    };
  }

  /// The file of a sticker message; null for a sticker that comes with the app.
  static LockedFile? stickerFile(String stickerId) =>
      starterAsset(stickerId) == null ? LockedSticker(stickerId) : null;

  /// [sendImage] of the chat repository, locked; null when the chat is not a private one.
  Future<Result<Message>?> sendPhoto(
    String conversationId,
    PickedImage image, {
    String body = '',
    String? replyTo,
  }) async {
    final store = phoneStoreOf(_ref);
    // A chat deleted on this phone while it goes out keeps nothing of it.
    DeleteStamp? asked;
    try {
      asked = await store?.deleteStamp();
    } catch (_) {
      // Not known: this phone holds the only readable copy, so it is kept.
    }
    final sent = await send(
      Message(
        id: image.id ?? randomMessageId(),
        conversationId: conversationId,
        senderId: _ref.read(currentUserIdProvider) ?? '',
        body: body.trim(),
        createdAt: DateTime.now(),
        replyTo: replyTo,
        localImage: image.bytes,
        attachmentPreview: image.preview,
        photoGroup: image.photoGroup,
      ),
      file: LockedPhoto(image.bytes),
    );
    // Only this phone can read it again.
    if (sent case Ok(:final value)) {
      await store?.upsertAll([value], askedAt: asked);
    }
    return sent;
  }

  /// Sends the locked file of [message] to an ordinary chat as [copy], opened: the server cannot copy what it cannot read. Null when [message] has no locked file.
  Future<Result<void>?> sendOpened(Message message, Message copy) async {
    final path = message.attachmentPath;
    if (path == null || AttachmentRef.parse(path).key == null) return null;
    if (message.stickerId != null) {
      // The sender's own sticker is not ours to use: it is sent as one of this member.
      final own = await _ref
          .read(stickerLibraryProvider.notifier)
          .ownSticker(message);
      return switch (own) {
        Ok(:final value) =>
          _ref
              .read(stickerRepositoryProvider)
              .send(copy.conversationId, copy.id, value, forwarded: true),
        Err(:final failure) => Err(failure),
      };
    }
    final LockedFile file;
    switch (await _fileOf(message)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        file = value;
    }
    switch (file) {
      case LockedPhoto(:final bytes):
        return _ref
            .read(chatRepositoryProvider)
            .sendImage(
              conversationId: copy.conversationId,
              image: PickedImage(
                bytes: bytes,
                contentType: 'image/${_photoType(bytes)}',
                extension: _photoType(bytes),
                forwarded: true,
                preview: copy.attachmentPreview,
                photoGroup: copy.photoGroup,
                id: copy.id,
              ),
              body: copy.body,
            );
      case LockedDocument(:final path, :final cover):
        final attached = copy.file!;
        String? thumbPath;
        if (cover != null) {
          thumbPath = '$path.cover';
          try {
            await File(thumbPath).writeAsBytes(cover, flush: true);
          } on FileSystemException {
            thumbPath = null; // the video goes without its picture
          }
        }
        return _ref
            .read(chatFileRepositoryProvider)
            .send(
              copy.conversationId,
              PickedFile(
                id: copy.id,
                path: path,
                name: attached.name,
                mime: attached.mime,
                size: attached.size,
                durationMs: attached.durationMs,
                waveform: attached.waveform,
                transcript: attached.transcript,
                thumbPath: thumbPath,
                forwarded: true,
              ),
            );
      case LockedPicture() || LockedSticker():
        return const Err(DeniedFailure());
    }
  }

  Future<Result<LockedFile>> _fileOf(Message message) async {
    final path = message.attachmentPath;
    if (path == null) return Ok(LockedSticker(message.stickerId ?? ''));
    if (message.file case final file?) {
      final files = _ref.read(deviceFilesProvider);
      var at = await files.storedPath(message.id, file.name);
      if (at == null) {
        final to = await files.pathFor(message.id, file.name);
        final got = await _ref
            .read(chatFileRepositoryProvider)
            .download(path, to, expectedSize: file.size);
        if (got case Err(:final failure)) return Err(failure);
        at = to;
      }
      if (!file.isVideo) return Ok(LockedDocument(at));
      final cover = await _bytes(AttachmentRef.parse(path).beside('.t'));
      return Ok(LockedDocument(at, cover: cover));
    }
    final bytes = message.localImage ?? await _bytes(AttachmentRef.parse(path));
    if (bytes == null) {
      return Err(NetworkFailure.localized((s) => s.failFileUnavailable));
    }
    return Ok(
      message.stickerId == null ? LockedPhoto(bytes) : LockedPicture(bytes),
    );
  }

  static String _photoType(Uint8List bytes) => switch (bytes) {
    [0x89, 0x50, ...] => 'png',
    [0x52, 0x49, 0x46, 0x46, ...] => 'webp',
    [0x47, 0x49, 0x46, ...] => 'gif',
    _ => 'jpeg',
  };

  Future<Uint8List?> _bytes(AttachmentRef at) async =>
      switch (await _ref.read(chatRepositoryProvider).attachmentBytes('$at')) {
        Ok(:final value) => value,
        Err() => null,
      };
}
