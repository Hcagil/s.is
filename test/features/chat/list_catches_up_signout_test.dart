import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';

const maya = Member(userId: 'u1', displayName: 'Maya');
final _t0 = DateTime.utc(2026, 9, 29, 12);

Message msg(String id, int minute, {String conv = 'c1', String from = 'u2'}) =>
    Message(
      id: id,
      conversationId: conv,
      senderId: from,
      body: 'body $id',
      createdAt: _t0.add(Duration(minutes: minute)),
    );

class _Session extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(maya);
  void emit(SessionState s) => state = AsyncData(s);
}

Future<void> eventually(
  bool Function() ok, {
  Duration within = const Duration(seconds: 2),
  String reason = '',
}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('never happened: $reason');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late ChatFake chat;
  late PushSourceFake push;
  late ProviderContainer c;

  ProviderContainer make() => ProviderContainer.test(
    overrides: [
      ...videoOverrides(),
      chatRepositoryProvider.overrideWithValue(chat),
      pushSourceProvider.overrideWithValue(push),
      sessionControllerProvider.overrideWith(_Session.new),
    ],
  );

  List<String> shown() =>
      c.read(messagesProvider).requireValue.map((m) => m.id).toList();
  MessagesController messages() => c.read(messagesProvider.notifier);
  ConversationListController list() =>
      c.read(conversationListProvider.notifier);
  Conversation row(String id) => c
      .read(conversationListProvider)
      .requireValue
      .singleWhere((r) => r.id == id);
  int count(String call, [int from = 0]) =>
      chat.calls.sublist(from).where((x) => x == call).length;

  Future<void> finished(int mark) async {
    await eventually(() => count('conversations', mark) >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }

  void fresh() {
    chat = ChatFake(self: 'u1', latency: const Duration(milliseconds: 2));
    push = PushSourceFake();
    chat.history['c1'] = [msg('m1', 1)];
    chat.conversationsResult = Ok([
      Conversation(
        id: 'c1',
        title: 'Bob',
        lastMessage: 'body m1',
        lastMessageAt: _t0.add(const Duration(minutes: 1)),
        lastSenderId: 'u2',
      ),
      Conversation(
        id: 'c2',
        title: 'Cy',
        lastMessage: 'older',
        lastMessageAt: _t0,
        lastSenderId: 'u3',
      ),
    ]);
  }

  setUp(() {
    fresh();
  });

  Future<void> loadList() async {
    c.listen(conversationListProvider, (_, _) {});
    await c.read(conversationListProvider.future);
    chat.confirmAllSubscription();
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  Future<int> joinsAfter(SessionState next, {required bool withCatchUp}) async {
    await loadList();
    chat.holdList();
    final mark = chat.calls.length;
    Future<void>? f;
    if (withCatchUp) {
      f = list().catchUp();
      await eventually(
        () => count('conversations', mark) >= 1,
        reason: 'held re-read',
      );
    }
    (c.read(sessionControllerProvider.notifier) as _Session).emit(next);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    chat.releaseList();
    if (f != null) await f;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return count('incomingAll', mark);
  }

  group(
    'ConversationListController.catchUp - session changes during re-read',
    () {
      setUp(() async {
        c = make();
        await c.read(sessionControllerProvider.future);
      });

      test('sign-out during the re-read', () async {
        final alone = await joinsAfter(const SignedOut(), withCatchUp: false);
        c.dispose();
        fresh();
        c = make();
        await c.read(sessionControllerProvider.future);
        final during = await joinsAfter(const SignedOut(), withCatchUp: true);
        expect(
          during,
          alone,
          reason: 'the old catchUp joined after the change',
        );
      });

      test('account switch during the re-read', () async {
        final alone = await joinsAfter(
          const Allowed(Member(userId: 'u9', displayName: 'Ida')),
          withCatchUp: false,
        );
        c.dispose();
        fresh();
        c = make();
        await c.read(sessionControllerProvider.future);
        final during = await joinsAfter(
          const Allowed(Member(userId: 'u9', displayName: 'Ida')),
          withCatchUp: true,
        );
        expect(
          during,
          alone,
          reason: 'the old catchUp joined after the change',
        );
      });

      test('control: no session change', () async {
        await loadList();
        chat.holdList();
        final mark = chat.calls.length;
        final f = list().catchUp();
        await eventually(
          () => count('conversations', mark) >= 1,
          reason: 'conversations appear after hold',
        );
        chat.releaseList();
        await f;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          count('incomingAll', mark),
          1,
          reason: 'exactly one join after re-read',
        );
      });
    },
  );
}
