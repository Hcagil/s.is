import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/application/share_wish.dart';
import 'package:sis/features/profile/domain/share_wish.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/core/failure.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import '../profile/settings_and_menu_test.dart' show config;
import '../profile/switch_told_test.dart' show openPrivacy, online, flip;
import 'lost_switch_test.dart' hide main;
import 'share_wish_support.dart';

class FullDisk extends Store {
  bool full = true;
  @override
  Future<void> save(String userId, Set<ShareKind> off) async {
    if (full) throw const FormatException('disk full');
    await super.save(userId, off);
  }
}

/// The first read fails, every later one works.
class FailsOnce extends Store {
  int failed = 0;
  @override
  Future<Set<ShareKind>> load(String userId) async {
    if (failed == 0) {
      failed++;
      throw const FormatException('broken');
    }
    return super.load(userId);
  }
}

class Unreadable extends Store {
  bool broken = false;
  @override
  Future<Set<ShareKind>> load(String userId) async {
    if (broken) throw const FormatException('broken');
    return super.load(userId);
  }
}

Future<void> pumpSis(
  WidgetTester t,
  Server server,
  ShareWishStore store,
) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(FakeAuth(session: true)),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(FakeChat()),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(server),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        shareWishStoreProvider.overrideWithValue(store),
      ],
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> endSis(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 10));
}

List<String> texts(WidgetTester t) => [
  for (final w in t.widgetList<Text>(find.byType(Text)))
    w.data ?? w.textSpan?.toPlainText() ?? '',
];

/// The notice that this phone could not keep the off.
final notKept = find.byKey(const ValueKey('shareOffNotKept'));

/// Ten minutes on the privacy page: the switch stays off, no such notice.
Future<void> quiet(WidgetTester t) async {
  for (var i = 0; i < 120; i++) {
    await t.pump(const Duration(seconds: 5));
    expect(online(t), isFalse, reason: 'the switch went on again');
    expect(notKept, findsNothing, reason: 'told without a reason');
  }
}

void main() {
  testWidgets('screen: the off is kept on the phone: no such notice', (
    t,
  ) async {
    final server = Server();
    await pumpSis(t, server, Store());
    await openPrivacy(t);
    server.refuse = const Err(offline);
    server.down = true;
    await flip(t);
    expect(notKept, findsNothing, reason: 'it was kept');
    await quiet(t);
    await endSis(t);
  });

  testWidgets(
    'screen: the kept off cannot be read once after a start: read again within a minute, then off, no notice',
    (t) async {
      final server = Server();
      final store = Unreadable()
        ..kept['u1'] = {ShareKind.presence}
        ..broken = true;
      await pumpSis(t, server, store);
      store.broken = false;
      await openPrivacy(t);
      await t.pump(const Duration(minutes: 1));
      await t.pumpAndSettle();
      await quiet(t);
      expect(server.profile.sharePresence, isFalse, reason: 'never sent');
      await endSis(t);
    },
  );

  testWidgets(
    'the off cannot be written on the phone: still off while the app is open, stored and sent later',
    (t) async {
      final server = Server();
      final store = FullDisk();
      final p = await open(t, server, store);
      server.refuse = const Err(offline);
      server.down = true;
      await p.share(false);
      await flush(t);
      expect(p.visible, isFalse, reason: 'fixture: hidden before the restart');
      expect(store.kept, isEmpty, reason: 'fixture: nothing was written');
      void off() => expect(p.visible, isFalse, reason: 'shown as online');
      await watch(t, const Duration(minutes: 2), off);

      store.full = false;
      await watch(t, const Duration(minutes: 10), off);
      expect(store.kept['u1'], {
        ShareKind.presence,
      }, reason: 'there is room again, but the off was never stored');

      server.refuse = null;
      server.down = false;
      await watch(t, const Duration(minutes: 10), off);
      expect(server.profile.sharePresence, isFalse, reason: 'never sent');
      await close(t, p);
    },
  );

  testWidgets(
    'control: the waiting off is written, then a restart: still off',
    (t) async {
      final server = Server();
      final store = Store();
      final p = await open(t, server, store);
      server.refuse = const Err(offline);
      server.down = true;
      await p.share(false);
      await flush(t);
      expect(p.visible, isFalse, reason: 'fixture: hidden before the restart');
      expect(store.kept['u1'], {
        ShareKind.presence,
      }, reason: 'fixture: off was written');
      await close(t, p);

      server.refuse = null;
      server.down = false;
      final q = await open(t, server, store);
      await watch(t, const Duration(minutes: 2), () {
        expect(q.visible, isFalse, reason: 'shown as online after a restart');
      });
      expect(server.profile.sharePresence, isFalse);
      await close(t, q);
    },
  );

  testWidgets('waiting off cannot be read once after a restart: still off', (
    t,
  ) async {
    final server = Server();
    final store = FailsOnce();
    store.kept['u1'] = {ShareKind.presence};
    server.down = true;
    final p = await open(t, server, store);
    await watch(t, const Duration(seconds: 30), () {
      expect(p.visible, isFalse, reason: 'fixture');
    });
    server.down = false;
    await watch(t, const Duration(minutes: 2), () {
      expect(
        p.visible,
        isFalse,
        reason: 'shown as online: the off was dropped',
      );
    });
    expect(store.failed, 1, reason: 'fixture: one read failed');
    expect(server.profile.sharePresence, isFalse);
    expect(server.profile.shareTyping, isTrue, reason: 'he left it on');
    expect(server.profile.shareLastSeen, isTrue, reason: 'he left it on');
    await close(t, p);
  });

  testWidgets(
    'waiting off that could not be read is still on the phone at the next start',
    (t) async {
      final server = Server();
      final store = Unreadable();
      store.kept['u1'] = {ShareKind.presence};
      store.broken = true;
      final p = await open(t, server, store);
      await watch(t, const Duration(minutes: 1), () {});
      await close(t, p);
      expect(store.kept['u1'], {
        ShareKind.presence,
      }, reason: 'erased from the phone');
      store.broken = false;
      final q = await open(t, server, store);
      await watch(t, const Duration(minutes: 2), () {});
      expect(q.visible, isFalse);
      expect(server.profile.sharePresence, isFalse);
      await close(t, q);
    },
  );

  testWidgets(
    'screen: the off cannot be written: he is told at once and only once, the switch stays off',
    (t) async {
      final server = Server();
      final store = FullDisk();
      await pumpSis(t, server, store);
      await openPrivacy(t);
      server.refuse = const Err(offline);
      server.down = true;
      await flip(t);
      expect(online(t), isFalse, reason: 'fixture');
      expect(notKept, findsOneWidget, reason: 'not told: ${texts(t)}');
      await t.pumpAndSettle(const Duration(seconds: 6));
      expect(notKept, findsNothing, reason: 'fixture: the notice is gone');

      store.full = false;
      await quiet(t);
      server.refuse = null;
      server.down = false;
      await quiet(t);
      expect(server.profile.sharePresence, isFalse, reason: 'never sent');
      await endSis(t);
    },
  );
}
