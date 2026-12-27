import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import 'lost_switch_test.dart' hide main;
import 'share_wish_support.dart';

void main() {
  testWidgets('the wish is on the phone before the request is answered', (
    t,
  ) async {
    final server = Slow();
    final p = await open(t, server, Store());
    server.saveHold = Completer<void>();
    unawaited(p.share(false));
    await flush(t);
    expect(p.store.kept['u1'], contains(ShareKind.presence));
    expect(p.visible, isFalse);
    final g = server.saveHold!;
    server.saveHold = null;
    g.complete();
    await flush(t);
    expect(p.store.kept['u1'] ?? <ShareKind>{}, isEmpty);
    await close(t, p);
  });

  testWidgets('another account wish does not hide me', (t) async {
    final store = Store()..kept['u2'] = {ShareKind.presence};
    final p = await open(t, Server(), store);
    expect(p.visible, isTrue);
    await close(t, p);
  });

  testWidgets('the wish goes at sign-out', (t) async {
    final server = Server();
    final p = await open(t, server, Store());
    server.refuse = const Err(offline);
    server.down = true;
    await p.share(false);
    await flush(t);
    expect(p.store.kept, isNotEmpty);
    p.session.become(const SignedOut());
    await flush(t);
    expect(p.store.kept, isEmpty);
    await close(t, p);
  });

  testWidgets('on from another device after the off was saved stays', (
    t,
  ) async {
    final server = Server();
    final p = await open(t, server, Store());
    await p.share(false);
    await flush(t);
    await close(t, p);
    server.profile = profile(presence: true);
    final q = await open(t, server, p.store);
    await watch(t, const Duration(minutes: 2), () {});
    expect(q.shown, isTrue);
    expect(q.visible, isTrue);
    await close(t, q);
  });

  testWidgets(
    'off on off quickly with answers in the wrong order: the last tap wins',
    (t) async {
      final server = Slow();
      final p = await open(t, server, Store());
      final g1 = server.saveHold = Completer<void>();
      final a = p.share(false);
      await flush(t);
      final g2 = server.saveHold = Completer<void>();
      final b = p.share(true);
      await flush(t);
      server.saveHold = null;
      await p.share(false);
      await flush(t);
      g2.complete();
      await flush(t);
      g1.complete();
      await a;
      await b;
      await flush(t);
      await watch(t, const Duration(minutes: 2), () {
        expect(p.visible, isFalse);
      });
      expect(p.shown, isFalse);
      expect(server.profile.sharePresence, isFalse);
      await close(t, p);
    },
  );

  testWidgets(
    'RUN4 an old answer on after a saved second off leaves the switch off',
    (t) async {
      final server = Slow();
      final p = await open(t, server, Store());
      server.refuse = const Err(offline);
      final old = server.loadGate = Completer<void>();
      await p.share(false);
      await flush(t);
      server.loadGate = null;
      server.refuse = null;
      await p.share(false);
      await flush(t);
      old.complete();
      await flush(t);
      await watch(t, const Duration(minutes: 5), () {
        expect(p.visible, isFalse);
        expect(p.shown, isFalse);
      });
      await close(t, p);
    },
  );

  testWidgets('RUN4 off without a connection is sent once more on reconnect', (
    t,
  ) async {
    final server = Server();
    final p = await open(t, server, Store());
    server.refuse = const Err(offline);
    server.down = true;
    await p.share(false);
    await flush(t);
    server.saves.clear();
    server.refuse = null;
    server.down = false;
    await watch(t, const Duration(minutes: 10), () {
      expect(p.visible, isFalse, reason: 'announced');
      expect(p.shown, isNot(true), reason: 'the switch jumped back');
    });
    expect(server.profile.sharePresence, isFalse);
    expect(server.saves.where((x) => x.sharePresence == false), hasLength(1));
    await close(t, p);
  });

  testWidgets('RUN4 a slow name save that answers after off changes nothing', (
    t,
  ) async {
    final server = Slow();
    final p = await open(t, server, Store());
    final g = server.saveHold = Completer<void>();
    final n = p.c.read(ownProfileProvider.notifier).save(displayName: 'Maya K');
    await flush(t);
    server.saveHold = null;
    await p.share(false);
    await flush(t);
    g.complete();
    await n;
    await flush(t);
    await watch(t, const Duration(minutes: 2), () {
      expect(p.visible, isFalse);
    });
    expect(p.shown, isFalse);
    await close(t, p);
  });

  testWidgets('RUN4 start while signed out removes a kept wish', (t) async {
    final store = Store()..kept['u1'] = {ShareKind.presence};
    final p = await open(
      t,
      Server()..down = true,
      store,
      Session(const SignedOut()),
    );
    await watch(t, const Duration(minutes: 1), () {});
    expect(p.store.kept, isEmpty);
    await close(t, p);
  });
}
