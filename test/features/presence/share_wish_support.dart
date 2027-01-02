import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/application/share_wish.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import '../../support/fakes.dart';
import 'lost_switch_test.dart' hide main;

class Store implements ShareWishStore {
  final kept = <String, Set<ShareKind>>{};

  @override
  Future<Set<ShareKind>> load(String userId) async => {...?kept[userId]};

  @override
  Future<void> save(String userId, Set<ShareKind> off) async {
    kept.clear();
    if (off.isNotEmpty) kept[userId] = {...off};
  }

  @override
  Future<void> clear() async => kept.clear();
}

/// Answers hold what the server had when asked (load) or after applying (save).
class Slow extends Server {
  Completer<void>? loadGate;
  Completer<void>? saveHold;

  @override
  Future<Result<OwnProfile>> load() async {
    final gate = loadGate;
    final answer = await super.load();
    if (gate != null) await gate.future;
    return answer;
  }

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
    final gate = saveHold;
    final answer = await super.save(
      displayName: displayName,
      tag: tag,
      onboardingDone: onboardingDone,
      sharePresence: sharePresence,
      shareTyping: shareTyping,
      shareLastSeen: shareLastSeen,
      shareReadStatus: shareReadStatus,
      avatarVisibility: avatarVisibility,
    );
    if (gate != null) await gate.future;
    return answer;
  }
}

class Session extends SessionController {
  Session([
    this.first = const Allowed(Member(userId: 'u1', displayName: 'Maya')),
  ]);
  final SessionState first;

  @override
  Future<SessionState> build() async => first;

  void become(SessionState s) => state = AsyncData(s);
}

class Phone {
  Phone(this.server, this.store, [Session? s]) : session = s ?? Session() {
    c = ProviderContainer.test(
      overrides: [
        presenceRepositoryProvider.overrideWithValue(presence),
        profileRepositoryProvider.overrideWithValue(server),
        chatRepositoryProvider.overrideWithValue(ChatFake()),
        sessionControllerProvider.overrideWith(() => session),
        shareWishStoreProvider.overrideWithValue(store),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(ownProfileProvider, (_, _) {});
    c.listen(onlineMembersProvider, (_, _) {});
  }

  final Server server;
  final Store store;
  final Session session;
  late final presence = PresenceFake(owner: server);
  late final ProviderContainer c;

  bool get visible => presence.announcing.isNotEmpty;
  bool? get shown => c.read(ownProfileProvider).value?.sharePresence;

  Future<Result<OwnProfile>> share(bool on) =>
      c.read(ownProfileProvider.notifier).setSharing(presence: on);
}

Future<Phone> open(
  WidgetTester t,
  Server server,
  Store store, [
  Session? s,
]) async {
  final p = Phone(server, store, s);
  await flush(t);
  await flush(t);
  return p;
}

Future<void> watch(WidgetTester t, Duration time, void Function() each) async {
  for (var i = 0; i < time.inSeconds ~/ 5; i++) {
    await t.pump(const Duration(seconds: 5));
    each();
  }
}

Future<void> close(WidgetTester t, Phone p) async {
  p.c.dispose();
  await t.pump(const Duration(minutes: 10));
}
