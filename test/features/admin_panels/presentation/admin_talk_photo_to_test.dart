import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/presentation/admin_talk_composer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';
import '../../../support/talk_picker_host.dart';

void main() {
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

  testWidgets('T1: existing conv, title shows To: title', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: 'Printing', gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To: Printing'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.length, 1);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T2: switch conv while preview open', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: 'Printing', gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    at.value = (conv: 'c2', title: 'Other', gen: 0);
    await h.go(t);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To: Printing'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T3: switch before sheet open', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: 'Printing', gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    at.value = (conv: 'c2', title: 'Other', gen: 0);
    await h.go(t);
    await h.tap(t, 'sheet-photo-p0');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To: Printing'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T4: replace composer after preview open', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: 'Printing', gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    at.value = (conv: 'c2', title: 'Other', gen: 1);
    await h.go(t);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To: Printing'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T5: new conv shows To a new conversation', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: null, title: null, gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To a new conversation'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], isNull);
    await h.close(t);
  });

  testWidgets('T6: switch to conv after preview open, still new', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier<({String? conv, String? title, int gen})>((
      conv: null,
      title: null,
      gen: 0,
    ));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    at.value = (conv: 'c2', title: 'Other', gen: 0);
    await h.go(t);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To a new conversation'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], isNull);
    await h.close(t);
  });

  testWidgets('T7: empty title shows no preview-to', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: '', gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    expect(find.byKey(const ValueKey('preview-to')), findsNothing);
    expect(find.textContaining('To:'), findsNothing);
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T8: null title shows no preview-to', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: null, gen: 0));
    await mount(t, h, at);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    expect(find.byKey(const ValueKey('preview-to')), findsNothing);
    expect(find.textContaining('To:'), findsNothing);
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T9: real screen, header name without number', (t) async {
    final h = TalkPickerHost();
    await h.open(t);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To: Topic'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });

  testWidgets('T10: numbered header, strip number', (t) async {
    final h = TalkPickerHost();
    // set fetch queue to include numbered header
    h.repo.fetchQueue = [
      [
        snapRow(
          1,
          1,
          cursor: 5,
          items: [
            h.items.first,
            AdminItem(
              id: 'c:c1',
              kind: 'talk',
              seq: 1,
              removed: false,
              fields: {
                'id': 'c1',
                'topic': 'Printing · 12',
                'at': 1000,
                'unread': false,
                'waiting': 0,
                'conv': true,
              },
            ),
          ],
        ),
      ],
    ];
    await h.open(t);
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('preview-to')),
        matching: find.text('To: Printing'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.tap(t, 'preview-send');
    await h.go(t, 40);
    expect(h.fileMessages.first['conv'], 'c1');
    await h.close(t);
  });
}
