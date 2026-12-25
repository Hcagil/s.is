import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/failures.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/file_repository.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'fakes.dart';
import 'file_fakes.dart';

/// What the app makes of one HTTP answer: the real SDK turns it into its own error
/// and readableFailure() classifies it, so no error shape is typed here from memory.
Future<Failure> failureFor(
  int status, {
  String body = 'busy',
  bool storage = false,
}) async {
  final c = SupabaseClient(
    'http://busy.test',
    'k',
    httpClient: MockClient(
      (r) async => http.Response(
        body,
        status,
        request: r,
        headers: {
          'content-type': body.startsWith('{')
              ? 'application/json'
              : 'text/plain',
        },
      ),
    ),
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  try {
    if (storage) {
      await c.storage
          .from('attachments')
          .uploadBinary('c1/x', Uint8List.fromList([1]));
    } else {
      await c.from('messages').insert({'id': 'x'});
    }
  } catch (e) {
    return readableFailure(e);
  } finally {
    await c.dispose();
  }
  throw StateError('HTTP $status was not an error');
}

class WaitingTry {
  WaitingTry(this.id, this.conversationId, this.body, {required this.media});
  final String id;
  final String conversationId;
  final String body;
  final bool media;
}

class WaitingServer {
  final tries = <WaitingTry>[];
  final accepted = <String>[];
  Future<Failure?> Function(WaitingTry t)? answer;

  int triesOf(String id) => tries.where((t) => t.id == id).length;

  Future<Result<Message>> take(WaitingTry t, Message row) async {
    tries.add(t);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final f = await answer?.call(t);
    if (f != null) return Err(f);
    accepted.add(t.id);
    return Ok(row);
  }
}

class WaitingChat extends ChatFake {
  WaitingChat(this.server) : super(self: 'u1');
  final WaitingServer server;

  /// While set, the chat list read is held.
  Completer<void>? listGate;
  int listReads = 0;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    listReads++;
    final gate = listGate;
    if (gate != null) await gate.future;
    return super.conversations();
  }

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) => server.take(
    WaitingTry(id, conversationId, body, media: false),
    Message(
      id: id,
      conversationId: conversationId,
      senderId: 'u1',
      body: body.trim(),
      createdAt: DateTime.now(),
      replyTo: replyTo,
    ),
  );

  @override
  Future<Result<Message>> sendImage({
    required String conversationId,
    required PickedImage image,
    String body = '',
    String? replyTo,
  }) => server.take(
    WaitingTry(image.id!, conversationId, body, media: true),
    Message(
      id: image.id!,
      conversationId: conversationId,
      senderId: 'u1',
      body: body.trim(),
      createdAt: DateTime.now(),
      attachmentPath: '$conversationId/${image.id}.png',
      replyTo: replyTo,
    ),
  );
}

class WaitingFiles implements ChatFileRepository {
  WaitingFiles(this.server);
  final WaitingServer server;

  @override
  Future<Result<Message>> send(
    String conversationId,
    PickedFile file, {
    String? replyTo,
    void Function(double fraction)? onProgress,
  }) => server.take(
    WaitingTry(file.id, conversationId, '', media: true),
    fileMessage(
      file.id,
      conversationId: conversationId,
      senderId: 'u1',
      name: file.name,
      mime: file.mime,
      size: file.size,
      durationMs: file.durationMs,
    ),
  );

  @override
  Future<Result<void>> download(
    String attachmentPath,
    String destPath, {
    void Function(double fraction)? onProgress,
    int? expectedSize,
  }) => throw UnimplementedError();
}
