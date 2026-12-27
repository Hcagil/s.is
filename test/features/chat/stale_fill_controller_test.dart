import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';

import '../../support/opener_fakes.dart' show ct;
import 'stale_page_controller_test.dart' hide main;

Future<List<Object?>> stored(App a, String id) async => [
  for (final r in await select(
    a.store,
    "SELECT body FROM messages WHERE id = '$id'",
  ))
    r['body'],
];

void main() {
  for (final conv in ['c1', 'g1']) {
    test(
      'a locked text received while the background fill asks survives ($conv)',
      () async {
        final a = await start();
        a.chat.history[conv] = [];
        a.chat.gate = Completer<void>();

        final fill = a.c.read(storeSyncProvider).run();
        unawaited(fill);

        await until(
          'the fill asked',
          () =>
              a.chat.calls.contains('messages:$conv') ||
              a.chat.calls.any((x) => x.startsWith('messages:')),
        );
        await quiet();

        final row = Message(
          id: '11111111-1111-4111-8111-111111111111',
          conversationId: conv,
          senderId: 'u2',
          body: lockedBodyPlaceholder,
          createdAt: DateTime.now(),
          ciphertext: ct('received'),
          olmType: 1,
        );

        a.engine.plain = encodeEnvelope(id: row.id, text: 'secret hi');
        a.chat.history[conv] = [row];

        // The chat stays closed: the message is opened and stored behind the fill.
        await a.store.upsertAll(
          await a.c.read(messageOpenerProvider).open([row]),
        );

        await lookAgain(() async {
          expect(await stored(a, row.id), ['secret hi'], reason: 'setup');
        });

        final held = a.chat.gate!;
        a.chat.gate = Completer<void>();
        held.complete();
        await quiet();
        await quiet();

        await lookAgain(() async {
          expect(a.chat.staleAnswers, greaterThan(0));
          expect(await stored(a, row.id), [
            'secret hi',
          ], reason: 'background fill: store');
        });
      },
    );
  }
}
