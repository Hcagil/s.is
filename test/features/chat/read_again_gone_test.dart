import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/mark_fakes.dart' show MarkFake;
import '../../support/offline_app.dart' show hop, listStored, startApp;
import '../../support/offline_net.dart' show Net;
import 'read_above_rig.dart';
import 'read_again_test.dart'
    show Again, phone, wait, liveFails, storeOf, endClean;

class Refusing extends Again {
  Refusing(super.net, super.server);
  bool refuse = false;
  int refusals = 0;
  @override
  Future<Result<void>> markRead(String id) async {
    if (refuse) {
      refusals++;
      return const Err(DeniedFailure());
    }
    return super.markRead(id);
  }
}

class Switch extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
  void to(Member m) => state = AsyncData(Allowed(m));
  void out() => state = const AsyncData(SignedOut());
}

Future<void> begin(
  WidgetTester t, {
  bool refusing = false,
  bool switching = false,
}) async {
  final rejoined = StreamController<void>.broadcast();
  addTearDown(rejoined.close);
  await startApp(
    t,
    net: Net(),
    dir: dir,
    key: key,
    rows: const [],
    history: const [],
    chatOf: (net) =>
        chat = phone = refusing ? Refusing(net, server) : Again(net, server),
    rejoined: rejoined.stream,
    extra: [
      chatMarkRepositoryProvider.overrideWithValue(MarkFake()),
      if (switching) sessionControllerProvider.overrideWith(Switch.new),
    ],
  );
  t.view.physicalSize = const Size(800, 1200);
  await listStored(t);
  chat.confirmAllSubscription();
  await hop(t);
  await openByTap(t);
  expect(server.unread, 0);
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);
  testWidgets('a refused mark is not asked again', (WidgetTester t) async {
    await begin(t, refusing: true);
    final p = phone as Refusing;
    p.refuse = true;
    chat.deliver(
      Message(
        id: 'c1-new-1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'live',
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await hop(t);
    await wait(t, 2);
    final r = p.refusals;
    expect(r, greaterThan(0));
    await wait(t, 60);
    expect(p.refusals, r);
    await endClean(t);
  });
  for (final out in [false, true]) {
    testWidgets(
      out ? 'signed out: the mark is gone' : 'another member: the mark is gone',
      (WidgetTester t) async {
        await begin(t, switching: true);
        // Signing out or switching makes another store; this one is ended too.
        final first = storeOf(t);
        await liveFails(t);
        final s = app(t).read(sessionControllerProvider.notifier) as Switch;
        if (out) {
          s.out();
        } else {
          s.to(const Member(userId: 'u3', displayName: 'Cem'));
        }
        await hop(t);
        phone.failMarks = 0;
        final asks = phone.asks;
        final told = server.told;
        await wait(t, 40);
        expect(phone.asks, asks);
        expect(server.told, told);
        await endClean(t, first);
      },
    );
  }
}
