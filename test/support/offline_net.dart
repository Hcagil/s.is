import 'dart:async';

import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/file_repository.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'fakes.dart';
import 'file_fakes.dart';

/// What the real repository says when there is no network (Turkish app).
const offlineText = 'Bağlantı yok. İnternetinizi kontrol edip tekrar deneyin.';

/// Fake network that can be toggled offline/online.
class Net {
  bool up = true;

  /// The history read fails while the rest of the network works.
  bool noHistory = false;

  /// The server refuses the next texts for good.
  bool refuseText = false;
  Duration? failAfter;
  final waiting = <Completer<void>>[];
  final sent = <String>[];

  /// The rows the server holds from accepted sends, in the order of sending.
  final rows = <Message>[];

  /// Realtime: set by [NetChat] to deliver an accepted row to listeners.
  void Function(Message)? echo;

  /// Keeps the accepted row; a later read answers it under the same id.
  Message keep(Message m) {
    sent.add(m.id);
    rows.add(m);
    Future<void>.delayed(const Duration(milliseconds: 10), () => echo?.call(m));
    return m;
  }

  Future<Failure?> gate() async {
    if (up) return null;
    final after = failAfter;
    if (after == null) {
      final c = Completer<void>();
      waiting.add(c);
      await c.future;
    } else {
      await Future<void>.delayed(after);
    }
    return const NetworkFailure(offlineText, retryable: true);
  }

  void restore() {
    up = true;
    for (final c in waiting) {
      c.complete();
    }
    waiting.clear();
  }
}

/// Chat fake that uses the fake network.
class NetChat extends ChatFake {
  NetChat(this.net) : super(self: 'u1') {
    net.echo = deliver;
  }
  final Net net;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return super.conversations();
  }

  @override
  Future<Result<List<Message>>> messages(String conversationId) async {
    if (net.noHistory) {
      return const Err(NetworkFailure(offlineText, retryable: true));
    }
    final f = await net.gate();
    if (f != null) return Err(f);
    final read = await super.messages(conversationId);
    return switch (read) {
      Ok(:final value) => Ok([
        ...value,
        ...net.rows.where((m) => m.conversationId == conversationId),
      ]),
      Err() => read,
    };
  }

  @override
  Future<Result<Stream<Message>>> incoming(String conversationId) async {
    if (!net.up) {
      final c = Completer<void>();
      net.waiting.add(c);
      await c.future;
    }
    return super.incoming(conversationId);
  }

  @override
  Future<Result<Stream<Message>>> incomingAll() async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return super.incomingAll();
  }

  @override
  Future<Result<List<Member>>> conversationMembers(String id) async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return super.conversationMembers(id);
  }

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    final f = await net.gate();
    if (f != null) return Err(f);
    if (net.refuseText) {
      return const Err(NetworkFailure('refused', retryable: false));
    }
    return Ok(
      net.keep(
        Message(
          id: id,
          conversationId: conversationId,
          senderId: 'u1',
          body: body.trim(),
          createdAt: DateTime.now(),
          replyTo: replyTo,
        ),
      ),
    );
  }

  @override
  Future<Result<Message>> sendImage({
    required String conversationId,
    required PickedImage image,
    String body = '',
    String? replyTo,
  }) async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return Ok(
      net.keep(
        Message(
          id: image.id!,
          conversationId: conversationId,
          senderId: 'u1',
          body: body.trim(),
          createdAt: DateTime.now(),
          attachmentPath: '$conversationId/${image.id}.png',
          replyTo: replyTo,
        ),
      ),
    );
  }
}

/// File repository that uses the fake network.
class NetFiles implements ChatFileRepository {
  NetFiles(this.net);
  final Net net;

  @override
  Future<Result<Message>> send(
    String conversationId,
    PickedFile file, {
    String? replyTo,
    void Function(double fraction)? onProgress,
  }) async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return Ok(
      net.keep(
        fileMessage(
          file.id,
          conversationId: conversationId,
          senderId: 'u1',
          name: file.name,
          mime: file.mime,
          size: file.size,
          durationMs: file.durationMs,
        ),
      ),
    );
  }

  @override
  Future<Result<void>> download(
    String attachmentPath,
    String destPath, {
    void Function(double fraction)? onProgress,
    int? expectedSize,
  }) => throw UnimplementedError();
}
