import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';

import '../../../support/admin_open_pages.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/page_walk.dart';
import 'admin_page_walk_test.dart' show pages, data, rig;

// RED today for a fault of main: on a light page some pages leave the clock white.
// The phone keeps the last style a page asked for.
void seed(WidgetTester t, Brightness b) {
  t.view.padding = const FakeViewPadding(top: 96);
  addTearDown(t.view.resetPadding);
  SystemChrome.setSystemUIOverlayStyle(
    b == Brightness.light
        ? SystemUiOverlayStyle.dark
        : SystemUiOverlayStyle.light,
  );
}

Future<void> clock(WidgetTester t, Brightness want, String where) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  expect(
    SystemChrome.latestStyle?.statusBarIconBrightness,
    want,
    reason: 'the clock on $where',
  );
}

TalkPickerHost host(Brightness b) => TalkPickerHost(
  brightness: b,
  extra: [
    adminFileActionsProvider.overrideWithValue(TextActions()),
    previewOpenerProvider.overrideWithValue((p) async => MockHandle()),
    previewViewProvider.overrideWithValue((uri) => const Text('mock view')),
  ],
);

final links = LinksRig();

void main() {
  setUp(links.setUp);
  setUpAll(loadAppFonts);
  setUp(rig.setUp);
  for (final b in Brightness.values) {
    final want = b == Brightness.light ? Brightness.dark : Brightness.light;
    linksScene(links, 'number page, ${b.name} mode: the clock is readable', (
      t,
    ) async {
      seed(t, b);
      links.q.brightness = b;
      links.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide Q-M-00002'),
        links.q.q('Q-M-00001', conv: 'c1', at: 3),
        links.q.q('Q-M-00002', at: 2),
      ]);
      await links.open(t, size: const Size(360, 800));
      await links.talk(t, 'c1');
      await links.tapLink(t, 'Q-M-00002', within: 'admin-msg-m1');
      expect(find.textContaining('text Q-M-00002'), findsWidgets);
      await clock(t, want, 'number page');
    });
    for (final page in pages.entries) {
      rig.scene('${page.key}, ${b.name} mode: the clock is readable', (
        t,
      ) async {
        seed(t, b);
        rig.brightness = b;
        rig.load(data());
        await rig.open(t, size: const Size(360, 800));
        await page.value(t);
        await clock(t, want, page.key);
      });
    }
    rig.scene('locked page, ${b.name} mode: the clock is readable', (t) async {
      seed(t, b);
      rig.brightness = b;
      rig.load(data());
      rig.unlock.result = AdminUnlockResult.cancelled;
      await rig.open(t, size: const Size(360, 800), locked: true);
      expect(find.text('Unlock'), findsOneWidget);
      await clock(t, want, 'locked page');
    });
    rig.scene('link page, ${b.name} mode: the clock is readable', (t) async {
      seed(t, b);
      rig.brightness = b;
      rig.repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
      );
      rig.load(data());
      await rig.open(t, size: const Size(360, 800), locked: true);
      expect(find.text('Link this phone'), findsOneWidget);
      await clock(t, want, 'link page');
    });
    rig.scene('load failed page, ${b.name} mode: the clock is readable', (
      t,
    ) async {
      seed(t, b);
      rig.brightness = b;
      rig.repo.statusResult = const Err<AdminStatus?>(
        NetworkFailure('no connection'),
      );
      rig.load(data());
      await rig.open(t, size: const Size(360, 800), locked: true);
      await clock(t, want, 'load failed page');
    });
    testWidgets('conversation, ${b.name} mode: the clock is readable', (
      t,
    ) async {
      final h = host(b);
      seed(t, b);
      await h.open(t);
      await clock(t, want, 'conversation');
      await h.close(t);
    });
    testWidgets('text viewer, ${b.name} mode: the clock is readable', (
      t,
    ) async {
      final h = host(b);
      seed(t, b);
      await h.open(t);
      await openPages['text file']!.show(t, h);
      expect(openPages['text file']!.mark, findsWidgets);
      await clock(t, want, 'text viewer');
      await h.close(t);
    });

    testWidgets('mock preview, ${b.name} mode: the clock is readable', (
      t,
    ) async {
      final h = host(b);
      seed(t, b);
      await h.open(t);
      await openPages['mock viewer']!.show(t, h);
      expect(openPages['mock viewer']!.mark, findsWidgets);
      await clock(t, want, 'mock preview');
      await h.close(t);
    });

    testWidgets(
      'after the text viewer, ${b.name} mode: the clock is readable',
      (t) async {
        final h = host(b);
        seed(t, b);
        await h.open(t);
        await openPages['text file']!.show(t, h);
        expect(openPages['text file']!.mark, findsWidgets);
        await t.binding.handlePopRoute();
        await h.go(t, 40);
        expect(openPages['text file']!.mark, findsNothing);
        await clock(t, want, 'the page after the text viewer');
        await h.close(t);
      },
    );

    testWidgets(
      'after the mock preview, ${b.name} mode: the clock is readable',
      (t) async {
        final h = host(b);
        seed(t, b);
        await h.open(t);
        await openPages['mock viewer']!.show(t, h);
        expect(openPages['mock viewer']!.mark, findsWidgets);
        await t.binding.handlePopRoute();
        await h.go(t, 40);
        expect(openPages['mock viewer']!.mark, findsNothing);
        await clock(t, want, 'the page after the mock preview');
        await h.close(t);
      },
    );
  }
}
