import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';

import '../../support/fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const offline = NetworkFailure('No connection', retryable: true);

class _Session extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
  void become(SessionState s) => state = AsyncData(s);
}

OwnProfile profile({bool presence = true}) => OwnProfile(
  userId: 'u1',
  displayName: 'Maya',
  tag: 'maya',
  onboardingDone: true,
  sharePresence: presence,
);

/// The server behind a bad line.
class Server extends ProfileFake {
  Server({bool presence = true}) : super(profile: profile(presence: presence));
  bool down = false; // loads fail too
  bool loseAnswer = false; // the save lands, its answer is lost
  Result<OwnProfile>? refuse; // the save does not land, this is the answer

  @override
  Future<Result<OwnProfile>> load() async =>
      down ? const Err(offline) : super.load();

  @override
  Future<Result<OwnProfile>> save({
    String? displayName,
    String? tag,
    bool? onboardingDone,
    bool? sharePresence,
    bool? shareTyping,
    bool? shareLastSeen,
    bool? shareReadStatus,
    AvatarVisibility? avatarVisibility,
  }) async {
    if (refuse != null) return refuse!;
    final r = await super.save(
      displayName: displayName,
      tag: tag,
      onboardingDone: onboardingDone,
      sharePresence: sharePresence,
      shareTyping: shareTyping,
      shareLastSeen: shareLastSeen,
      shareReadStatus: shareReadStatus,
      avatarVisibility: avatarVisibility,
    );
    return loseAnswer ? const Err(offline) : r;
  }
}

class App {
  App(this.server) {
    c = ProviderContainer.test(
      overrides: [
        presenceRepositoryProvider.overrideWithValue(presence),
        profileRepositoryProvider.overrideWithValue(server),
        chatRepositoryProvider.overrideWithValue(ChatFake()),
        sessionControllerProvider.overrideWith(() => session),
      ],
    );
    c.listen(ownProfileProvider, (_, _) {});
    c.listen(onlineMembersProvider, (_, _) {});
  }

  final Server server;
  late final presence = PresenceFake(owner: server);
  final session = _Session();
  late final ProviderContainer c;

  bool get visible => presence.announcing.isNotEmpty;
  bool? get shown => c.read(ownProfileProvider).value?.sharePresence;

  Future<Result<OwnProfile>> share(bool on) =>
      c.read(ownProfileProvider.notifier).setSharing(presence: on);
}

Future<void> flush(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(Duration.zero);
  }
}

Future<App> start(WidgetTester t, Server server) async {
  final a = App(server);
  await flush(t);
  await flush(t);
  return a;
}

/// Lets [time] of fake clock pass in small steps, checking [each] after every step.
Future<void> pass(
  WidgetTester t,
  Duration time, [
  void Function()? each,
]) async {
  for (var s = 0; s < time.inSeconds; s += 5) {
    await t.pump(const Duration(seconds: 5));
    await flush(t);
    each?.call();
  }
}

/// Not visible to anybody at any step of [time].
Future<void> hidden(WidgetTester t, App a, Duration time, String why) =>
    pass(t, time, () => expect(a.visible, isFalse, reason: why));

Future<void> end(WidgetTester t, App a) async {
  a.c.dispose();
  await t.pump(const Duration(minutes: 10));
}

void main() {
  testWidgets('last seen off, the save fails: the phone stops reporting', (
    WidgetTester t,
  ) async {
    final a = await start(t, Server());
    a.server.refuse = const Err(offline);
    a.server.down = true;
    await a.c.read(ownProfileProvider.notifier).setSharing(lastSeen: false);
    await flush(t);
    final before = a.presence.touches;
    final report = a.c.read(lastSeenReporterProvider)();
    await flush(t);
    await report;
    expect(a.presence.touches, before, reason: 'reported while not known');
    await end(t, a);
  });

  // Real time: a throttle on the wall clock would swallow a second signal
  // under a fake clock and let this pass for the wrong reason.
  test(
    'typing off, the save fails: no typing signal leaves the phone',
    () async {
      final server = Server();
      final presence = PresenceFake();
      final c = ProviderContainer.test(
        overrides: [
          presenceRepositoryProvider.overrideWithValue(presence),
          profileRepositoryProvider.overrideWithValue(server),
          chatRepositoryProvider.overrideWithValue(ChatFake()),
          sessionControllerProvider.overrideWith(_Session.new),
        ],
      );
      await settled(c);
      c.listen(ownProfileProvider, (_, _) {});
      c.listen(typingProvider, (_, _) {});
      c.read(openConversationProvider.notifier).open('c1');
      await c.read(ownProfileProvider.future);
      int sent() => presence.typingChannels.fold<int>(
        0,
        (n, ch) => n + ch.signals + ch.signalsAfterClose,
      );
      Future<void> until(bool Function() ok, String what) async {
        for (var i = 0; i < 250 && !ok(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(ok(), isTrue, reason: 'setup: $what');
      }

      await until(() => presence.typingChannels.isNotEmpty, 'channel open');
      c.read(typingProvider.notifier).signalTyping();
      await until(() => sent() == 1, 'the first signal is sent');

      server.refuse = const Err(offline);
      server.down = true;
      await c.read(ownProfileProvider.notifier).setSharing(typing: false);
      await Future<void>.delayed(
        typingEvery + const Duration(milliseconds: 200),
      );
      c.read(typingProvider.notifier).signalTyping();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(sent(), 1, reason: 'signalled while not known');
    },
  );

  testWidgets(
    'off, the answer is lost: the phone leaves at once and the switch shows off once asked',
    (WidgetTester t) async {
      final a = await start(t, Server());
      expect(a.visible, isTrue, reason: 'setup: visible');
      a.server.loseAnswer = true;
      a.server.down = true;
      final r = await a.share(false);
      await flush(t);
      expect(r, isA<Err<OwnProfile>>(), reason: 'the switch says it failed');
      expect(a.visible, isFalse, reason: 'at once');
      await hidden(t, a, const Duration(minutes: 2), 'the value is not known');
      a.server.down = false;
      await pass(t, const Duration(minutes: 5));
      expect(a.shown, isFalse, reason: 'the real value, asked by itself');
      expect(a.visible, isFalse, reason: 'the server says off');
      await end(t, a);
    },
  );

  testWidgets(
    'off, an error answer: invisible until the real value is known, then on again',
    (WidgetTester t) async {
      final a = await start(t, Server());
      expect(a.visible, isTrue, reason: 'setup: visible');
      a.server.refuse = const Err(ProviderFailure('nope'));
      a.server.down = true;
      final r = await a.share(false);
      await flush(t);
      expect(r, isA<Err<OwnProfile>>(), reason: 'the switch says it failed');
      expect(a.visible, isFalse, reason: 'at once');
      await hidden(t, a, const Duration(minutes: 2), 'the value is not known');
      a.server.down = false;
      await pass(t, const Duration(minutes: 5));
      expect(a.shown, isTrue, reason: 'the real value');
      expect(a.visible, isTrue, reason: 'the server still says on');
      await end(t, a);
    },
  );

  testWidgets('off with no connection, back much later: the off is sent', (
    WidgetTester t,
  ) async {
    final a = await start(t, Server());
    a.server.refuse = const Err(offline);
    a.server.down = true;
    await a.share(false);
    await flush(t);
    expect(a.visible, isFalse, reason: 'at once');
    await hidden(t, a, const Duration(minutes: 30), 'no connection yet');
    a.server.refuse = null;
    a.server.down = false;
    await hidden(
      t,
      a,
      const Duration(minutes: 5),
      'the off is still to be sent',
    );
    expect(a.server.profile.sharePresence, isFalse, reason: 'the off was sent');
    expect(a.shown, isFalse, reason: 'the switch stays where he put it');
    await end(t, a);
  });

  testWidgets('on, the answer is lost: invisible until the server says yes', (
    WidgetTester t,
  ) async {
    final a = await start(t, Server(presence: false));
    expect(a.visible, isFalse, reason: 'setup: off');
    a.server.loseAnswer = true;
    a.server.down = true;
    final r = await a.share(true);
    await flush(t);
    expect(r, isA<Err<OwnProfile>>(), reason: 'the switch says it failed');
    await hidden(
      t,
      a,
      const Duration(minutes: 2),
      'the server has not said yes',
    );
    a.server.down = false;
    await pass(t, const Duration(minutes: 5));
    expect(a.shown, isTrue, reason: 'the server saved it: asked by itself');
    expect(a.visible, isTrue, reason: 'the server says yes');
    await end(t, a);
  });

  testWidgets('off, answer lost, app closed before it is known', (
    WidgetTester t,
  ) async {
    final a = await start(t, Server());
    final server = a.server;
    server.loseAnswer = true;
    server.down = true;
    await a.share(false);
    await flush(t);
    await end(t, a);
    final b = await start(t, server);
    await hidden(t, b, const Duration(minutes: 1), 'reopened, value not known');
    server.down = false;
    await hidden(t, b, const Duration(minutes: 5), 'the server says off');
    expect(b.shown, isFalse);
    await end(t, b);
  });

  testWidgets('off, answer lost, signed out before it is known', (
    WidgetTester t,
  ) async {
    final a = await start(t, Server());
    a.server.loseAnswer = true;
    a.server.down = true;
    await a.share(false);
    await flush(t);
    a.session.become(const SignedOut());
    await flush(t);
    a.server.down = false;
    await hidden(t, a, const Duration(minutes: 5), 'signed out');
    a.session.become(const Allowed(me));
    await flush(t);
    await hidden(t, a, const Duration(minutes: 1), 'signed in again, off');
    await end(t, a);
  });

  testWidgets('a failed switch does not keep the next sign-in hidden', (
    WidgetTester t,
  ) async {
    final a = await start(t, Server());
    a.server.refuse = const Err(offline);
    a.server.down = true;
    await a.share(false);
    await flush(t);
    a.session.become(const SignedOut());
    await flush(t);
    a.server.refuse = null;
    a.server.down = false;
    a.session.become(const Allowed(me));
    await flush(t);
    await pass(t, const Duration(minutes: 5));
    expect(a.visible, isTrue, reason: 'the server says on');
    await end(t, a);
  });
}
