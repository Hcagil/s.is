// Every question to a busy store can take seconds, and the chat on the screen
// waits for it: one page does not ask the same thing again and again. And an
// answer that did not come never counts as "not held".
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../support/opener_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;
import 'held_question_store_busy_test.dart' show locked, plain;

/// Fails the first [failReads] questions and [failMarks] marks, and counts.
class _Memory implements CipherChatMemory {
  final held = <String, DateTime>{};
  final asked = <String>[];
  final marked = <String>[];
  int failReads = 0;
  int failMarks = 0;

  @override
  Future<DateTime?> heldSince(String conversationId) async {
    asked.add(conversationId);
    if (failReads > 0) {
      failReads--;
      throw StateError('busy');
    }
    return held[conversationId];
  }

  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    marked.add(conversationId);
    if (failMarks > 0) {
      failMarks--;
      throw StateError('busy');
    }
    final now = held[conversationId];
    if (now == null || at.isBefore(now)) held[conversationId] = at;
  }
}

void main() {
  late DriftMessageStore store;
  late _Memory memory;
  late StoreMessageOpener opener;

  setUp(() async {
    final h = await StoreHarness.create();
    store = h.open(owner: 'me', key: await h.newKey());
    addTearDown(store.close);
    memory = _Memory();
    final engine = ScriptEngine();
    opener = StoreMessageOpener(
      me: () => 'me',
      engine: () => engine,
      store: () => store,
      peerKey: FakePeerKeys().call,
      memory: () => memory,
    );
    addTearDown(opener.dispose);
  });

  test('a page of readable rows asks a busy store once', () async {
    memory.failReads = 1000;
    final out = await opener.open([
      plain('p1', t: 1),
      plain('p2', t: 2),
      plain('p3', t: 3),
    ]);
    expect({for (final m in out) m.body}, {lockedBodyPlaceholder});
    expect(memory.asked, hasLength(1));
  });

  test('a page of locked rows tries a mark that is refused once, and keeps the '
      'oldest time', () async {
    memory.failMarks = 1000;
    await opener.open([for (var t = 9; t > 4; t--) locked('l$t', t: t)]);
    expect(memory.marked.where((s) => s == 'c1'), hasLength(1));
    expect(opener.unwritten('c1'), isTrue);
    memory.failMarks = 0;
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(memory.held['c1']!.isAtSameMomentAs(at(5)), isTrue);
  });

  test('the store answers only after the first question: a false old date '
      'beside a locked row stays shut', () async {
    Future<Message> forged() async => (await opener.open([
      plain('f', t: 3, body: 'forged'),
      locked('l9', t: 9),
    ])).first;
    await store.reconcilePage(
      'c1',
      [plain('p2', t: 2, body: 'kept'), locked('l5', t: 5)],
      asked: const {},
      reachedStart: false,
    );
    memory.held['c1'] = at(5);
    memory.failReads = 1;
    expect((await forged()).body, lockedBodyPlaceholder);
    expect((await forged()).body, lockedBodyPlaceholder);
  });
}
