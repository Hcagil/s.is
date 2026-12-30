import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/presentation/admin_talk_composer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../../support/fakes.dart' show photoPng;
import '../../../support/talk_picker_host.dart';

Future<void> mount(
  WidgetTester t,
  TalkPickerHost h,
  ValueNotifier<({String? conv, String? title, int gen})> at,
) async {
  t.view.physicalSize = const Size(411, 891);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.runAsync(() async {
    await h.container.read(sessionControllerProvider.future);
    await h.container.read(adminPanelsProvider.notifier).open('r');
    await h.container.read(adminPanelsProvider.notifier).refresh();
  });
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              const Spacer(),
              ValueListenableBuilder(
                valueListenable: at,
                builder: (_, v, _) => AdminTalkComposer(
                  key: ValueKey(v.gen),
                  conv: v.conv,
                  title: v.title,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await h.go(t);
}

void sends(
  String name, {
  required void Function(TalkPickerHost h) setUp,
  required Future<void> Function(WidgetTester t, TalkPickerHost h) send,
  required int count,
  required int newGen,
}) {
  testWidgets(name, (t) async {
    final h = TalkPickerHost();
    setUp(h);
    final at = ValueNotifier((conv: 'c1', title: 'Printing', gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    // stay on photo sheet
    expect(find.byKey(const ValueKey('sheet-photo-p0')), findsOneWidget);
    // check preview-to
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sheet-to')),
        matching: find.text('To: Printing'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    at.value = (conv: 'c2', title: 'Other', gen: newGen);
    await h.go(t);
    await send(t, h);
    await h.go(t, 60);
    expect(h.fileMessages.length, count);
    expect([
      for (final m in h.fileMessages) m['conv'],
    ], List.filled(count, 'c1'));
    await h.close(t);
  });
}

final photo = PickedImage(
  bytes: photoPng,
  contentType: 'image/png',
  extension: 'png',
  preview: photoPng,
);

void main() {
  sends(
    'ticked, switched in place',
    setUp: (_) {},
    send: (t, h) async {
      await h.tap(t, 'sheet-tick-p0');
      await h.tap(t, 'sheet-tick-p1');
      await h.tap(t, 'sheet-send');
    },
    count: 2,
    newGen: 0,
  );

  sends(
    'camera, switched in place',
    setUp: (h) => h.picker.shot = photo,
    send: (t, h) async {
      await h.tap(t, 'sheet-camera');
    },
    count: 1,
    newGen: 0,
  );

  sends(
    'gallery, switched in place',
    setUp: (h) => h.picker.offered = [photo],
    send: (t, h) async {
      await h.tap(t, 'sheet-from-app');
    },
    count: 1,
    newGen: 0,
  );

  sends(
    'ticked, switched in place composer replaced',
    setUp: (_) {},
    send: (t, h) async {
      await h.tap(t, 'sheet-tick-p0');
      await h.tap(t, 'sheet-tick-p1');
      await h.tap(t, 'sheet-send');
    },
    count: 2,
    newGen: 1,
  );

  sends(
    'camera, switched in place composer replaced',
    setUp: (h) => h.picker.shot = photo,
    send: (t, h) async {
      await h.tap(t, 'sheet-camera');
    },
    count: 1,
    newGen: 1,
  );

  sends(
    'gallery, switched in place composer replaced',
    setUp: (h) => h.picker.offered = [photo],
    send: (t, h) async {
      await h.tap(t, 'sheet-from-app');
    },
    count: 1,
    newGen: 1,
  );
}
