import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/profile/domain/own_profile.dart';

import 'lost_switch_test.dart' hide main;

/// The first [fails] sends never reach the server.
class Flaky extends Server {
  int fails = 0;
  int tries = 0;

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
    tries++;
    if (fails > 0) {
      fails--;
      return const Err(offline);
    }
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
  testWidgets('the resend fails twice and then works', (WidgetTester t) async {
    final server = Flaky();
    final a = await start(t, server);
    server.fails = 3;
    await a.share(false);
    await flush(t);
    await hidden(t, a, const Duration(minutes: 30), 'announced');
    expect(server.profile.sharePresence, isFalse);
    expect(a.shown, isFalse);
    expect(
      server.tries,
      4,
      reason: 'the tap, two failed resends, one that works',
    );
    await end(t, a);
  });

  testWidgets('the server keeps on for a long time', (WidgetTester t) async {
    final server = Flaky();
    final a = await start(t, server);
    server.fails = 1000;
    await a.share(false);
    await flush(t);
    await pass(t, const Duration(minutes: 30), () {
      expect(a.visible, isFalse, reason: 'announced');
      expect(a.shown, isNot(true), reason: 'the switch jumped back');
    });
    expect(server.tries, greaterThan(4), reason: 'it stopped asking');
    expect(server.tries, lessThan(20), reason: 'the pauses are gone');
    server.fails = 0;
    await pass(t, const Duration(minutes: 10));
    expect(server.profile.sharePresence, isFalse);
    final sent = server.tries;
    await pass(t, const Duration(minutes: 30));
    expect(server.tries, sent, reason: 'still sending after it worked');
    await end(t, a);
  });
}
