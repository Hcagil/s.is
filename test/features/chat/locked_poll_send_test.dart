// sendPoll in a private chat: the poll goes through LockedSender with its
// options on the message, is kept on the phone, and never reaches createPoll
// unless the chat is not a private one.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/locked_sender.dart';
import 'package:sis/features/chat/domain/locked_files.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

import '../../support/chat_launcher.dart' show SignedInForTests;
import '../../support/fakes.dart';
import '../../support/poll_fakes.dart';
import '../../support/reaction_fakes.dart';
import '../../support/video_fakes.dart';

const _offline = Err<Message>(NetworkFailure('off', retryable: true));
const _ct = QueuedCiphertext('QUFB', 1);

class _Sender implements LockedSender {
  /// Per try; null = not a private chat.
  final answers = <FutureOr<Result<Message>?> Function(Message m)>[];
  final sent = <Message>[];
  final kept = <QueuedCiphertext?>[];

  @override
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
    sent.add(message);
    this.kept.add(kept);
    await Future<void>.delayed(Duration.zero);
    final answer = answers.removeAt(0);
    if (kept == null) onLocked?.call(_ct);
    return await answer(message);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Sender sender;
  late PollFake server;
  late ProviderContainer c;

  setUp(() async {
    sender = _Sender();
    server = PollFake();
    c = await settled(
      ProviderContainer.test(
        overrides: [
          ...videoOverrides(),
          chatRepositoryProvider.overrideWithValue(
            ChatFake(self: 'u1')..history['c1'] = [],
          ),
          reactionRepositoryProvider.overrideWithValue(ReactionFake()),
          pollRepositoryProvider.overrideWithValue(server),
          sessionControllerProvider.overrideWith(SignedInForTests.new),
          lockedSenderProvider.overrideWithValue(sender),
        ],
      ),
    );
    c.read(openConversationProvider.notifier).open('c1');
    c.listen(messagesProvider, (_, _) {});
    c.listen(pollsProvider, (_, _) {});
    await c.read(messagesProvider.future);
    await c.read(pollsProvider.future);
  });

  List<Message> shown() => c.read(messagesProvider).requireValue;

  Future<Result<void>> send() => c
      .read(messagesProvider.notifier)
      .sendPoll(
        const PollDraft(
          question: ' Lunch? ',
          options: ['Pizza ', '', 'Soup'],
          multiple: true,
          anonymous: true,
        ),
      );

  Message stored(Message m) => Message(
    id: m.id,
    conversationId: m.conversationId,
    senderId: m.senderId,
    body: m.body,
    createdAt: m.createdAt,
    poll: true,
    lockedPoll: m.lockedPoll,
  );

  test('goes locked, options and settings on the message', () async {
    sender.answers.add((m) => Ok(stored(m)));
    expect(await send(), isA<Ok<void>>());
    final m = shown().single;
    expect(m.isPending, isFalse);
    expect(m.body, 'Lunch?');
    expect(m.lockedPoll!.options, ['Pizza', 'Soup']);
    expect((m.lockedPoll!.multiple, m.lockedPoll!.anonymous), (true, true));
    expect(server.createCalls, isEmpty);
  });

  test(
    'a failure takes the bubble away and sends nothing another way',
    () async {
      sender.answers.add((_) => const Err(PeerKeysMissingFailure()));
      final r = await send();
      expect((r as Err<void>).failure, isA<PeerKeysMissingFailure>());
      expect(shown(), isEmpty);
      expect(server.createCalls, isEmpty);
    },
  );

  test('a lost answer: once more with the same bytes', () async {
    sender.answers.addAll([(_) => _offline, (m) => Ok(stored(m))]);
    expect(await send(), isA<Ok<void>>());
    expect(sender.kept, [null, _ct]);
    expect(sender.sent[0].id, sender.sent[1].id);
    expect(shown(), hasLength(1));
  });

  test('a group locked in the meantime: locked on the second go', () async {
    sender.answers.addAll([(_) => null, (m) => Ok(stored(m))]);
    server.onCreate = (_, _, _) async => const Err(GroupKeysStaleFailure());
    expect(await send(), isA<Ok<void>>());
    expect(server.createCalls, hasLength(1));
    expect(shown().single.lockedPoll!.options, ['Pizza', 'Soup']);
  });

  test('not a private chat: created as ever', () async {
    sender.answers.add((_) => null);
    expect(await send(), isA<Ok<void>>());
    expect(server.createCalls, hasLength(1));
    expect(shown().single.lockedPoll, isNull);
  });
}
