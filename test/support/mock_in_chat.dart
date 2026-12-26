import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../features/admin_panels/application/admin_file_fakes.dart';
import 'l10n.dart';
import 'question_links_reading.dart';
import 'question_links_rig.dart';

/// The font of the app: the test font is much wider than any real one.
Future<void> loadAppFont() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final inter = FontLoader('Inter');
  for (final w in [400, 500, 600, 700]) {
    inter.addFont(
      File('assets/fonts/Inter-$w.ttf')
          .readAsBytes()
          .then(ByteData.sublistView),
    );
  }
  await inter.load();
}

/// A long chat with the card of a mock in the middle, on the real pages.
class MockInChat {
  MockInChat(this.r) : p = LinksReading(r);
  final LinksRig r;
  final LinksReading p;

  final viewer = find.text('mock view', skipOffstage: false);
  Finder card(String file) => byK('admin-mock-row-$file');

  /// The word Approved on the card of [file].
  Finder mark(String file) => find.descendant(
    of: card(file),
    matching: find.text(l10nEn.adminMockApproved),
  );

  /// Loads c1: 60 one-line messages, 2 s apart, the mock file arriving between m29 and m30;
  /// [texts] replaces the text of single messages. The question q asks [question].
  void load({Map<int, String> texts = const {}, String? question}) {
    r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
    r.load(
      [
        convOf('c1'),
        for (var i = 0; i < 60; i++)
          says(
            'c1',
            'm$i',
            texts[i] ?? 'line $i',
            at: testNowSeconds - 59 + 2 * i,
            seq: 2 + i,
          ),
        if (question != null)
          r.q.q('Q-M-00001', conv: 'c1', question: question),
      ],
      files: [mockFile('f1', 5, '1' * 32, version: 1)],
    );
  }

  /// Opens the chat and drags until the card of [file] is wholly in view.
  Future<void> toCard(WidgetTester t, {String file = 'f1'}) async {
    await r.open(t, size: const Size(411, 891));
    await r.talk(t, 'c1');
    for (var i = 0; i < 40; i++) {
      final c = card(file);
      if (c.evaluate().isNotEmpty) {
        final rect = t.getRect(c);
        if (rect.top > p.barBottom(t) + 60 && rect.bottom < p.boxTop(t) - 60) {
          r.q.now = r.q.now.add(const Duration(minutes: 5));
          return;
        }
      }
      await p.drag(t, 120);
    }
    fail('setup: the card can be reached');
  }

  /// Every message in view and the card, with its place.
  Map<String, double> places(WidgetTester t, {String file = 'f1'}) => {
    for (final (id, y) in p.shown(t)) id: y,
    if (card(file).evaluate().isNotEmpty) 'card': t.getTopLeft(card(file)).dy,
  };

  void samePlaces(
    WidgetTester t,
    Map<String, double> before, {
    String file = 'f1',
  }) {
    final now = places(t, file: file);
    expect(
      now.keys,
      unorderedEquals(before.keys),
      reason: 'the same messages are in view',
    );
    for (final e in before.entries) {
      expect(
        now[e.key],
        closeTo(e.value, 0.5),
        reason: '${e.key} did not move',
      );
    }
  }

  List<Object?> get approvals => [
    for (final m in r.q.repo.sent)
      if ('${m['text']}'.startsWith('Approved')) m['text'],
  ];

  /// Draws until the mock is gone; true when it goes.
  Future<bool> untilClosed(WidgetTester t) async {
    for (var i = 0; i < 100; i++) {
      if (page.evaluate().isEmpty) return true;
      await step(t);
    }
    return false;
  }

  /// The page of the opened mock: its Close button.
  final page = find.text(l10nEn.adminPreviewClose, skipOffstage: false);

  Future<void> step(WidgetTester t) async {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await t.pump(const Duration(milliseconds: 20));
  }

  Future<void> closeBy(WidgetTester t, String how) async {
    if (how == 'Close') {
      await t.tap(find.text(l10nEn.adminPreviewClose));
    } else {
      await t.binding.handlePopRoute();
    }
    expect(await untilClosed(t), isTrue, reason: 'the mock closes');
    await r.go(t);
  }

  /// The mark now: how visible it is, and its size. Null: no mark.
  (double, Size)? markNow(WidgetTester t, String file) {
    final found = mark(file).evaluate();
    if (found.isEmpty) return null;
    var light = 1.0;
    found.first.visitAncestorElements((e) {
      final w = e.widget;
      if (w.key == ValueKey('admin-mock-row-$file')) return false;
      if (w is FadeTransition) light *= w.opacity.value;
      if (w is Opacity) light *= w.opacity;
      return true;
    });
    return (light, t.getSize(card(file)));
  }

  /// The chat did not jump: everything moved by the same few pixels at most, less than one message.
  void noJump(WidgetTester t, Map<String, double> before) {
    final now = places(t);
    final both = before.keys.where(now.containsKey).toList();
    expect(
      both.length,
      greaterThanOrEqualTo(before.length - 1),
      reason: 'the same messages are in view',
    );
    for (final id in both) {
      expect(
        (now[id]! - before[id]!).abs(),
        lessThan(50),
        reason: '$id did not jump',
      );
    }
  }

  Future<void> openMockTab(WidgetTester t) async {
    await t.dragUntilVisible(
      byK('admin-bar-5'),
      byK('admin-bottom-bar'),
      const Offset(-150, 0),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(byK('admin-bar-5'));
  }
}
