// Signing out while an "off" has not reached the server yet: SIS says so
// first and the person chooses (stay signed in, or sign out anyway).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import '../../support/fakes.dart';
import '../profile/settings_and_menu_test.dart' show signOut;
import '../profile/switch_told_test.dart' show flip, online, openPrivacy;
import 'lost_off_test.dart' show FullDisk, endSis, pumpSis, texts;
import 'lost_switch_test.dart' show Server, offline;
import 'share_wish_support.dart' show Store;

Finder _key(String k) => find.byKey(ValueKey(k));
final title = _key('shareOffNotSentTitle');
final body = _key('shareOffNotSentBody');
final stay = _key('shareOffNotSentStay');
final leave = _key('shareOffNotSentSignOut');
final signIn = find.text('Continue with Google');

FakeAuth auth(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(SisApp)))
            .read(authRepositoryProvider)
        as FakeAuth;

/// From the privacy page back to the chat list.
Future<void> home(WidgetTester t) async {
  await t.pumpAndSettle(const Duration(seconds: 6));
  await t.pageBack();
  await t.pumpAndSettle();
  await t.pageBack();
  await t.pumpAndSettle();
}

/// "Off" is set without a connection, then he goes back to the chat list.
Future<Server> unsentOff(WidgetTester t, ShareWishStore store) async {
  final server = Server();
  await pumpSis(t, server, store);
  await openPrivacy(t);
  server.refuse = const Err(offline);
  server.down = true;
  await flip(t);
  expect(online(t), isFalse, reason: 'fixture');
  await home(t);
  return server;
}

void boxShown(WidgetTester t) {
  expect(
    title,
    findsOneWidget,
    reason: 'signed out without a word: ${texts(t)}',
  );
  expect(body, findsOneWidget);
  expect(stay, findsOneWidget);
  expect(leave, findsOneWidget);
  expect(auth(t).signOuts, 0, reason: 'signed out before the person chose');
}

void main() {
  for (final (name, make) in <(String, ShareWishStore Function())>[
    ('the off is kept on the phone', Store.new),
    ('the off could not be written on the phone', FullDisk.new),
  ]) {
    testWidgets('$name: signing out says so first', (WidgetTester t) async {
      await unsentOff(t, make());
      await signOut(t);
      boxShown(t);
      await endSis(t);
    });
  }

  testWidgets(
    'stay signed in: still signed in, the off still waits and is sent later',
    (WidgetTester t) async {
      final store = Store();
      final server = await unsentOff(t, store);
      expect(store.kept['u1'], {ShareKind.presence}, reason: 'fixture');
      await signOut(t);
      boxShown(t);
      await t.tap(stay);
      await t.pumpAndSettle();
      expect(title, findsNothing);
      expect(auth(t).signOuts, 0);
      expect(signIn, findsNothing);
      expect(store.kept['u1'], {ShareKind.presence});
      server.refuse = null;
      server.down = false;
      for (var i = 0; i < 120; i++) {
        await t.pump(const Duration(seconds: 5));
      }
      expect(
        server.profile.sharePresence,
        isFalse,
        reason: 'the off was never sent',
      );
      await endSis(t);
    },
  );

  testWidgets(
    'sign out anyway: signed out, nothing of the off left on the phone',
    (WidgetTester t) async {
      final store = Store();
      await unsentOff(t, store);
      expect(store.kept['u1'], {ShareKind.presence}, reason: 'fixture');
      await signOut(t);
      boxShown(t);
      await t.tap(leave);
      await t.pumpAndSettle();
      expect(auth(t).signOuts, 1);
      expect(signIn, findsOneWidget);
      expect(store.kept, isEmpty);
      await endSis(t);
    },
  );

  testWidgets('no unsent off: no box', (WidgetTester t) async {
    await pumpSis(t, Server(), Store());
    await signOut(t);
    expect(title, findsNothing);
    expect(auth(t).signOuts, 1);
    expect(signIn, findsOneWidget);
    await endSis(t);
  });

  testWidgets('the off reached the server: no box', (WidgetTester t) async {
    final server = Server();
    await pumpSis(t, server, Store());
    await openPrivacy(t);
    await flip(t);
    expect(server.profile.sharePresence, isFalse, reason: 'fixture');
    await home(t);
    await signOut(t);
    expect(title, findsNothing);
    expect(auth(t).signOuts, 1);
    await endSis(t);
  });
}
