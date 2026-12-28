import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/profile/domain/own_profile.dart';

import 'lost_switch_test.dart' hide main;
import 'share_wish_support.dart';

/// Send 1 never arrives; send 2 (the resend) is slow to arrive.
class Racing extends Server {
  int sends = 0;
  final gate = Completer<void>();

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
    final n = ++sends;
    if (n == 1) return const Err(offline);
    if (n == 2) await gate.future;
    return super.save(
      displayName: displayName,
      tag: tag,
      onboardingDone: onboardingDone,
      sharePresence: sharePresence,
      shareTyping: shareTyping,
      shareLastSeen: shareLastSeen,
      shareReadStatus: shareReadStatus,
      avatarVisibility: avatarVisibility,
    );
  }
}

void main() {
  testWidgets(
    'on tapped while a resend is on its way: switch and server agree',
    (WidgetTester t) async {
      final server = Racing();
      final a = await start(t, server);
      await a.share(false);
      await flush(t);
      expect(server.sends, 2, reason: 'setup: the resend is out');
      final on = a.share(true);
      await flush(t);
      server.gate.complete();
      await flush(t);
      await on;
      await pass(t, const Duration(minutes: 10));
      expect(a.shown, server.profile.sharePresence);
      expect(a.visible, a.shown);
      await end(t, a);
    },
  );

  testWidgets('off saved with its answer lost, then on from another device', (
    WidgetTester t,
  ) async {
    final server = Server()..loseAnswer = true;
    final store = Store();
    final p = await open(t, server, store);
    await p.share(false);
    await flush(t);
    await watch(t, const Duration(minutes: 1), () {});
    server.loseAnswer = false;
    expect(server.profile.sharePresence, isFalse, reason: 'setup: saved');
    await close(t, p);
    server.profile = profile(presence: true);
    final sent = server.saves.length;
    final q = await open(t, server, store);
    await watch(t, const Duration(minutes: 5), () {});
    expect(server.saves.length, sent, reason: 'off was sent again');
    expect(q.shown, isTrue);
    expect(q.visible, isTrue);
    await close(t, q);
  });
}
