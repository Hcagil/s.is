import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import 'package:sis/features/chat/domain/gallery.dart';
import 'package:sis/features/chat/domain/external_picker.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/attach_flow.dart';
import '../../support/fakes.dart';
import '../../support/video_fakes.dart';

import 'package:sis/l10n/app_localizations.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

GalleryFake galleryAt(GalleryAccess access) => GalleryFake(
  access: access,
  photos: const [GalleryPhoto('p1')],
  allowed: const ['p1'],
)..thumbnails['p1'] = photoPng;

Future<void> pump(
  WidgetTester tester,
  ChatFake chat,
  Gallery gallery,
  ExternalPicker picker,
) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  final container = await settled(
    ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        galleryProvider.overrideWithValue(gallery),
        externalPickerProvider.overrideWithValue(picker),
        sessionControllerProvider.overrideWith(_SignedIn.new),
      ],
    ),
  );
  container.read(openConversationProvider.notifier).open('c1');
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MessageScreen(title: 'Bob'),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('the main chat view shows no line', (tester) async {
    await pump(
      tester,
      ChatFake(),
      galleryAt(GalleryAccess.full),
      ExternalPickerFake(),
    );
    await openGrid(tester);
    await openViewer(tester, 'p1');
    expect(key('preview-page'), findsOneWidget);
    expect(key('preview-to'), findsNothing);
    expect(find.textContaining('To: '), findsNothing);
    expect(find.text('To a new conversation'), findsNothing);
    expect(tester.getRect(key('preview-count')).left, 72);
  });

  testWidgets('the main chat sheet has no line and nothing moved', (
    tester,
  ) async {
    await pump(
      tester,
      ChatFake(),
      galleryAt(GalleryAccess.full),
      ExternalPickerFake(),
    );
    await openGrid(tester);
    expect(key('sheet-to'), findsNothing);
    expect(find.textContaining('To: '), findsNothing);
    final at = tester.getTopLeft(key('sheet-camera'));
    expect(at, offsetMoreOrLessEquals(const Offset(2.0, 406.6), epsilon: 0.1));
  });

  test('the two texts', () {
    final tr = lookupAppLocalizations(const Locale('tr'));
    expect(tr.adminSendTo('Printing'), 'Sohbet: Printing');
    expect(tr.adminSendToNew, 'Yeni sohbet');
    final en = lookupAppLocalizations(const Locale('en'));
    expect(en.adminSendTo('Printing'), 'To: Printing');
    expect(en.adminSendToNew, 'To a new conversation');
  });
}
