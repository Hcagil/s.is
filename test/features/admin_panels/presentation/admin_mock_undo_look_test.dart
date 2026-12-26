import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/appearance/domain/appearance_settings.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

/// Taps Approve in the opened mock and stops at the first frame with the bar.
Future<void> untilBar(WidgetTester t, TakeBackHost h) async {
  await h.openMock(t, 'f1');
  await t.tap(k('admin-preview-approve'));
  for (var i = 0; i < 100 && undoBar.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(undoBar, findsOneWidget, reason: 'the bar comes');
}

/// Lets [ms] pass in steps of 50.
Future<void> pass(WidgetTester t, int ms) async {
  for (var i = 0; i < ms; i += 50) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

final closeButton = k('admin-mock-undo-close');

Future<void> show(WidgetTester t, TakeBackHost h, String bar) async {
  await untilBar(t, h);
  if (bar == 'taken back') {
    await h.press(t, undoButton);
  } else if (bar == 'not sent') {
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await h.press(t, undoButton);
    h.repo.sendResult = null;
  }
}

class ThemedHost extends TakeBackHost {
  ThemedHost(this.palette, Brightness b) : super(brightness: b);
  final AppThemeId palette;
  @override
  Future<void> home(WidgetTester t) async {
    t.view.physicalSize = const Size(411, 891);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: sisTheme(brightness, theme: palette),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('base-open'),
                  onPressed: () => showAdminPanels(ctx),
                  child: const Text('Base'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }
}

void noWordCut(WidgetTester t) {
  for (final e
      in find
          .descendant(of: undoBar, matching: find.byType(RichText))
          .evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    final text = p.text.toPlainText();
    for (final m in RegExp(r'\S+').allMatches(text)) {
      final boxes = p.getBoxesForSelection(
        TextSelection(baseOffset: m.start, extentOffset: m.end),
      );
      expect(
        boxes.map((b) => b.top.round()).toSet().length,
        lessThanOrEqualTo(1),
        reason: 'word "${m.group(0)}" is cut',
      );
    }
    expect(p.didExceedMaxLines, isFalse, reason: text);
  }
}

void main() {
  setUpAll(loadAppFont);

  // Test group 1
  for (final w in [320.0, 360.0]) {
    for (final s in [1.0, 1.3, 2.0]) {
      for (final bar in ['approved', 'taken back', 'not sent']) {
        testWidgets('sizes $w x$s $bar', (WidgetTester t) async {
          final h = TakeBackHost();
          await h.start(t);
          await show(t, h, bar);
          t.view.physicalSize = Size(w, 891);
          t.platformDispatcher.textScaleFactorTestValue = s;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          expect(t.takeException(), isNull);
          noWordCut(t);
          final targets = <Finder>[
            closeButton,
            if (bar == 'approved') undoButton,
            if (bar == 'not sent') retryButton,
          ];
          for (final f in targets) {
            final r = t.getRect(f);
            expect(r.width, greaterThanOrEqualTo(48));
            expect(r.height, greaterThanOrEqualTo(48));
            expect(r.left, greaterThanOrEqualTo(0));
            expect(r.right, lessThanOrEqualTo(w));
            expect(r.bottom, lessThanOrEqualTo(891));
            expect(r.top, greaterThanOrEqualTo(0));
          }
          if (targets.length == 2) {
            final a = t.getRect(targets[0]);
            final b = t.getRect(targets[1]);
            final gapX = a.left - b.right;
            final gapY = a.top - b.bottom;
            expect(
              gapX >= 8 || gapY >= 8,
              isTrue,
              reason: 'at least 8 apart: $a $b',
            );
          }
          await h.close(t);
        });
      }
    }
  }

  // Test group 2
  for (final id in AppThemeId.values) {
    for (final b in Brightness.values) {
      for (final bar in ['approved', 'not sent']) {
        testWidgets('contrast ${id.name} ${b.name} $bar', (
          WidgetTester t,
        ) async {
          final h = ThemedHost(id, b);
          await h.start(t);
          await show(t, h, bar);
          final button = bar == 'approved' ? undoButton : retryButton;
          await expectLater(
            t,
            meetsGuideline(
              CustomMinimumContrastGuideline(
                finder: find.descendant(
                  of: button,
                  matching: find.byType(RichText),
                ),
                minimumRatio: 4.5,
              ),
            ),
          );
          for (final m in t.widgetList<Material>(
            find.descendant(of: button, matching: find.byType(Material)),
          )) {
            expect(m.color == null || m.color!.a == 0, isTrue);
          }
          await h.close(t);
        });
      }
    }
  }

  // Test group 3
  testWidgets(
    'the bar words are as big as a mock row title, Undo as a button',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      final title = t
          .renderObject<RenderParagraph>(
            find.descendant(
              of: mockRow('f2'),
              matching: find.textContaining('Other'),
            ),
          )
          .text
          .style!
          .fontSize;
      await show(t, h, 'approved');
      for (final label in ['Approved', 'Undo']) {
        final p = t.renderObject<RenderParagraph>(
          find.descendant(of: undoBar, matching: find.text(label)),
        );
        final button = Theme.of(t.element(undoBar))
            .textTheme
            .labelLarge!
            .fontSize;
        expect(
          p.text.style!.fontSize,
          label == 'Undo' ? button : title,
          reason: label,
        );
      }
      await h.close(t);
    },
  );
}
