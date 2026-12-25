import 'package:flutter_test/flutter_test.dart';

import '../../support/invite_ui_world.dart';
import '../../support/l10n.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/invite_link.dart';

import '../../support/waiting_server.dart';

Future<String> seed(WidgetTester t, InviteWorld w, String conv) async {
  await t.runAsync(() => w.invite.resetInviteLink(conv));
  final res = await t.runAsync(() => w.invite.inviteLink(conv));
  final link = (res as Ok).value as InviteLink;
  return link.token;
}

Future<void> paste(WidgetTester t, InviteWorld w, String text) async {
  await pumpApp(t, w);
  await openNewChat(t);
  await tapKey(t, 'join-with-link');
  await t.enterText(byKey('join-link-field'), text);
  await t.pump(const Duration(milliseconds: 200));
  await tapKey(t, 'join-link-continue');
}

void main() {
  late Failure busy;

  setUpAll(() async {
    busy = await failureFor(503);
  });

  testWidgets('a busy server on Continue does not claim there is no internet', (
    WidgetTester t,
  ) async {
    final w = InviteWorld();
    w.invite.titles['g2'] = 'Chess club';
    final token = await seed(t, w, 'g2');
    w.invite.failNext = busy;
    await paste(t, w, token);
    expect(find.text(l10nEn.joinLinkOffline), findsNothing);
    expect(byKey('join-link-page'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a busy server on Join does not show the no-connection page', (
    WidgetTester t,
  ) async {
    final w = InviteWorld();
    w.invite.titles['g2'] = 'Chess club';
    final token = await seed(t, w, 'g2');
    await paste(t, w, token);
    w.invite.failNext = busy;
    await tapKey(t, 'invite-join-button');
    expect(byKey('invite-join-offline-page'), findsNothing);
    expect(byKey('invite-join-page'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets(
    'a busy server on reset does not show the offline box and keeps the link',
    (WidgetTester t) async {
      final w = InviteWorld();
      await t.runAsync(() => w.invite.resetInviteLink('g1', validDays: 7));
      await openGroupPage(t, w);
      await tapKey(t, 'setting-invite-link');
      final oldLink = await t.runAsync(() => w.invite.inviteLink('g1')) as Ok;
      final oldToken = (oldLink.value as InviteLink).token;
      w.invite.failNext = busy;
      await tapKey(t, 'invite-reset');
      await tapKey(t, 'invite-confirm-ok');
      expect(byKey('invite-offline-box'), findsNothing);
      expect(find.textContaining(oldToken), findsWidgets);
      await t.pump(const Duration(seconds: 30));
    },
  );
}
