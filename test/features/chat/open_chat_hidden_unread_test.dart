import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/read_marks.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/notifications/application/badge_controller.dart';
import 'package:sis/features/notifications/domain/push.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import '../../support/last_session_fakes.dart';

const maya = Member(userId: 'u1', displayName: 'Maya');
final _t0 = DateTime.utc(2026, 9, 29, 12);
const bob = Member(userId: 'u2', displayName: 'Bob');

Message msg(String id, int minute, {String conv = 'c1', String from = 'u2'}) =>
    Message(
      id: id,
      conversationId: conv,
      senderId: from,
      body: 'body $id',
      createdAt: _t0.add(Duration(minutes: minute)),
    );

Conversation conv(String id, {int unread = 0}) => Conversation(
  id: id,
  other: bob,
  lastMessage: 'body m1',
  lastMessageAt: _t0.add(const Duration(minutes: 1)),
  lastSenderId: 'u2',
  unread: unread,
);

class _In extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(maya);
}

OwnProfile _profile() => OwnProfile(
  userId: 'u1',
  displayName: 'Maya',
  tag: 'maya',
  onboardingDone: true,
  shareReadStatus: true,
);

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

Future<void> settle([int ms = 40]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

class BadgeFake implements AppBadge {
  final sets = <int>[];
  @override
  Future<void> set(int count) async => sets.add(count);
}

void main() {
  late ChatFake chat;
  late PushSourceFake push;
  late ProfileFake profiles;
  late ProviderContainer c;
  late MemorySnapshotStore saved;
  late BadgeFake badge;

  Future<void> make() async {
    badge = BadgeFake();
    saved = MemorySnapshotStore();
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(chat),
        pushSourceProvider.overrideWithValue(push),
        profileRepositoryProvider.overrideWithValue(profiles),
        sessionControllerProvider.overrideWith(_In.new),
        appBadgeProvider.overrideWithValue(badge),
        chatListSnapshotStoreProvider.overrideWithValue(saved),
      ],
    );
    await c.read(sessionControllerProvider.future);
    c.listen(ownProfileProvider, (_, _) {});
    await c.read(ownProfileProvider.future);
  }

  int count(String call, [int from = 0]) =>
      chat.calls.sublist(from).where((x) => x == call).length;
  Conversation row(String id) => c
      .read(conversationListProvider)
      .requireValue
      .singleWhere((r) => r.id == id);
  List<String> shown() =>
      c.read(messagesProvider).requireValue.map((m) => m.id).toList();

  Future<void> loadList() async {
    c.listen(conversationListProvider, (_, _) {});
    await c.read(conversationListProvider.future);
    chat.confirmAllSubscription();
    await settle(20);
  }

  Future<void> open(String id) async {
    c.listen(messagesProvider, (_, _) {});
    c.listen(readMarksProvider, (_, _) {});
    c.read(openConversationProvider.notifier).open(id);
    await c.read(messagesProvider.future);
    chat.confirmSubscription();
    await c.read(readMarksProvider.future);
    await settle(20);
  }

  Future<void> listCaughtUp(int mark) async {
    await eventually(
      () => count('conversations', mark) >= 2,
      reason: 'the list re-read twice',
    );
    await settle(30);
  }

  void hide() => c.read(appVisibleProvider.notifier).set(false);

  Future<void> back() async {
    final mark = chat.calls.length;
    c.read(appVisibleProvider.notifier).set(true);
    c.read(resumeCatchUpProvider)();
    await listCaughtUp(mark);
  }

  void server(int unread, String last, int minute) {
    chat.conversationsResult = Ok([
      Conversation(
        id: 'c1',
        other: bob,
        lastMessage: 'body $last',
        lastMessageAt: _t0.add(Duration(minutes: minute)),
        lastSenderId: 'u2',
        unread: unread,
      ),
      conv('c2'),
    ]);
  }

  Future<void> arrives(String id, int minute, {String from = 'u2'}) async {
    chat.deliver(msg(id, minute, from: from));
    await eventually(() => shown().contains(id));
    await settle();
  }

  setUp(() {
    chat = ChatFake(self: 'u1', latency: const Duration(milliseconds: 2));
    push = PushSourceFake();
    profiles = ProfileFake(profile: _profile());
    chat.history['c1'] = [msg('m1', 1)];
    chat.conversationsResult = Ok([conv('c1'), conv('c2')]);
    chat.readMarksData['c1'] = [
      ReadMark(userId: 'u2', shares: true, readAt: _t0),
    ];
  });

  group('open chat hidden unread', () {
    setUp(() async {
      await make();
      await loadList();
      await open('c1');
      c.listen(badgeSyncProvider, (_, _) {});
    });

    // A 1:1 row counts a live message by itself, without asking the server:
    // that is the moment the push receiver's saved list depends on.
    test('hidden: each message counts, nobody is told it was read', () async {
      final marked = chat.markedRead.length;
      hide();
      final calls = chat.calls.length;
      await arrives('m2', 2);
      await arrives('m3', 3);
      expect(row('c1').unread, 2);
      expect(chat.markedRead.sublist(marked), isEmpty);
      expect(
        count('conversations', calls),
        0,
        reason: 'counted by the row itself',
      );
    });

    test('visible: a message in the open chat still does not count', () async {
      await arrives('m2', 2);
      expect(row('c1').unread, 0);
    });

    test('on return everything is read at once, told once', () async {
      hide();
      await arrives('m2', 2);
      await arrives('m3', 3);
      final marked = chat.markedRead.length;
      server(0, 'm3', 3);
      await back();
      expect(row('c1').unread, 0);
      expect(chat.markedRead.sublist(marked), ['c1']);
    });

    test('the same message twice while hidden counts once', () async {
      hide();
      final m2 = msg('m2', 2);
      chat.deliver(m2);
      await settle();
      chat.deliver(m2);
      await settle();
      expect(row('c1').unread, 1);
    });

    test('my own message while hidden does not count', () async {
      hide();
      await arrives('m2', 2, from: 'u1');
      expect(row('c1').unread, 0);
    });

    test(
      'marking read fails on the first return: the next return clears it',
      () async {
        hide();
        await arrives('m2', 2);
        server(1, 'm2', 2);
        chat.markReadResult = const Err(NetworkFailure('offline'));
        await back();
        chat.markReadResult = null;
        server(0, 'm2', 2);
        final marked = chat.markedRead.length;
        hide();
        await back();
        expect(chat.markedRead.sublist(marked), ['c1']);
        expect(row('c1').unread, 0);
      },
    );

    test(
      'after the return the next message in the open chat does not count',
      () async {
        hide();
        await arrives('m2', 2);
        server(0, 'm2', 2);
        await back();
        await arrives('m3', 3);
        expect(row('c1').unread, 0);
      },
    );

    test(
      'the app icon follows: up while hidden, down to 0 on return',
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        hide();
        await arrives('m2', 2);
        await eventually(
          () => badge.sets.isNotEmpty && badge.sets.last == 1,
          within: const Duration(seconds: 4),
          reason: 'badge up',
        );
        server(0, 'm2', 2);
        await back();
        await eventually(
          () => badge.sets.last == 0,
          within: const Duration(seconds: 4),
          reason: 'badge down',
        );
      },
    );

    test(
      'the saved list says unread while hidden, read after the return',
      () async {
        hide();
        await arrives('m2', 2);
        await eventually(
          () => saved.list?.singleWhere((x) => x.id == 'c1').unread == 1,
          within: const Duration(seconds: 4),
          reason: 'saved unread',
        );
        server(0, 'm2', 2);
        await back();
        await eventually(
          () => saved.list?.singleWhere((x) => x.id == 'c1').unread == 0,
          within: const Duration(seconds: 4),
          reason: 'saved read',
        );
      },
    );
  });
}
