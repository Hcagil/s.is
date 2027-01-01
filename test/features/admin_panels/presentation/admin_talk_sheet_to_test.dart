import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/presentation/admin_talk_composer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/chat/domain/gallery.dart';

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

  Future<void> openSheet(WidgetTester t, TalkPickerHost h) async {
    await h.tap(t, 'admin-talk-attach');
    await h.tap(t, 'attach-photo');
  }

  void lineIs(WidgetTester t, String x) {
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sheet-to')),
        matching: find.text(x),
        matchRoot: true,
      ),
      findsOneWidget,
    );
  }

  testWidgets('A: existing conv, title shows To: Topic', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: 'Topic', gen: 0));
    await mount(t, h, at);
    await openSheet(t, h);
    lineIs(t, 'To: Topic');
    await h.close(t);
  });

  testWidgets('B: loading recent gallery, title shows To: Topic', (t) async {
    final h = TalkPickerHost();
    h.gallery.holdRecent();
    final at = ValueNotifier((conv: 'c1', title: 'Topic', gen: 0));
    await mount(t, h, at);
    await openSheet(t, h);
    lineIs(t, 'To: Topic');
    await h.close(t);
  });

  testWidgets('C: no access, allow sheet shows To: Topic', (t) async {
    final h = TalkPickerHost();
    h.gallery.access = GalleryAccess.denied;
    final at = ValueNotifier((conv: 'c1', title: 'Topic', gen: 0));
    await mount(t, h, at);
    await openSheet(t, h);
    expect(find.byKey(const ValueKey('sheet-allow')), findsOneWidget);
    lineIs(t, 'To: Topic');
    await h.close(t);
  });

  testWidgets('D: real Talk list, new conversation', (t) async {
    final h = TalkPickerHost();
    await h.home(t);
    await t.tap(find.byKey(const ValueKey('base-open')));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await t.pumpAndSettle();
    await openSheet(t, h);
    lineIs(t, 'To a new conversation');
    await h.tap(t, 'sheet-tick-p0');
    await h.tap(t, 'sheet-send');
    await h.go(t, 60);
    expect(h.fileMessages.length, 1);
    expect(h.fileMessages.first['conv'], isNull);
    await h.close(t);
  });

  testWidgets('E: mount with title empty and conv c1, no sheet-to', (t) async {
    final h = TalkPickerHost();
    final at = ValueNotifier((conv: 'c1', title: '', gen: 0));
    await mount(t, h, at);
    await openSheet(t, h);
    expect(find.byKey(const ValueKey('sheet-to')), findsNothing);
    expect(find.textContaining('To: '), findsNothing);
    await h.close(t);
  });

  testWidgets('F: long title with text scale factor', (t) async {
    final h = TalkPickerHost();
    t.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final long = 'Very long conversation name ' * 8;
    final at = ValueNotifier((conv: 'c1', title: long, gen: 0));
    await mount(t, h, at);
    await openSheet(t, h);
    expect(t.takeException(), isNull);
    final w = t.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('sheet-to')),
        matching: find.byType(Text),
        matchRoot: true,
      ),
    );
    expect(w.maxLines, 1);
    expect(w.overflow, TextOverflow.ellipsis);
    final rect = t.getRect(find.byKey(const ValueKey('sheet-to')));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(411));
    await h.close(t);
  });

  testWidgets('G: style checks and preview-to after photo tap', (t) async {
    final h = TalkPickerHost();
    await h.open(t);
    await openSheet(t, h);
    TextStyle styleOf(String key) {
      final element = find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Text),
            matchRoot: true,
          )
          .evaluate()
          .first;
      return DefaultTextStyle.of(element).style
          .merge((element.widget as Text).style);
    }

    expect(styleOf('sheet-to').fontSize, 13);
    expect(styleOf('sheet-to').fontWeight, FontWeight.w400);
    expect((styleOf('sheet-to').height! * 13).round(), 16);

    await h.tap(t, 'sheet-photo-p0');
    await h.go(t);
    expect(styleOf('preview-to').fontSize, 13);
    expect(styleOf('preview-to').fontWeight, FontWeight.w400);
    expect((styleOf('preview-to').height! * 13).round(), 16);
    await h.close(t);
  });
}
