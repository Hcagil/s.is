import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';
import '../../../support/talk_place_rig.dart' show saysLine;
import '../application/admin_file_fakes.dart' show testNowSeconds;

const copper = Color(0xff9a5f3d);
const quiet = Color(0xff6e5d56);

Future<TakeBackHost> openChat(WidgetTester t) async {
  final h = TakeBackHost();
  await h.start(t);
  await h.computer(
    t,
    (seq) => [
      saysLine(
        'o1',
        testNowSeconds - 20,
        from: 'owner',
        text: 'mine',
        seq: seq,
      ),
      saysLine('m1', testNowSeconds - 19, text: 'theirs', seq: seq),
      for (var n = 5; n <= 9; n++)
        saysLine(
          'n$n',
          testNowSeconds - 40 + n,
          text: '${'word ' * n}Q-M-00109 end',
          seq: seq,
        ),
    ],
  );
  await h.openTab(t, 'Talk');
  await h.tap(t, 'admin-conv-tile-c1');
  await h.go(t);
  return h;
}

BoxDecoration card(WidgetTester t, String key) => t
    .widgetList<DecoratedBox>(
      find.descendant(of: k(key), matching: find.byType(DecoratedBox)),
    )
    .map((w) => w.decoration)
    .whereType<BoxDecoration>()
    .firstWhere((d) => d.borderRadius != null);

Color? iconColor(WidgetTester t, String key) {
  final f = find.descendant(of: k(key), matching: find.byType(Icon));
  return t.widget<Icon>(f).color ?? IconTheme.of(t.element(f)).color;
}

Color? textColor(WidgetTester t, String key, Pattern text) {
  final f = find.descendant(of: k(key), matching: find.textContaining(text));
  final w = t.widget<Text>(f.first);
  return DefaultTextStyle.of(t.element(f.first)).style.merge(w.style).color;
}

/// What is drawn on the screen from [top] down, pixel by pixel.
Future<Uint8List> drawnBelow(WidgetTester t, double top) async {
  final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
  final size = t.view.physicalSize;
  final bytes = await t.runAsync(() async {
    final image = await layer.toImage(
      Rect.fromLTRB(0, top, size.width, size.height),
    );
    final data = await image.toByteData();
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

Future<TakeBackHost> openLongChat(WidgetTester t) async {
  final h = TakeBackHost();
  await h.start(t);
  await h.computer(
    t,
    (seq) => List.generate(
      30,
      (n) => saysLine(
        'x$n',
        testNowSeconds + 60 + n,
        from: 'owner',
        text: 'line $n',
        seq: seq,
      ),
    ),
  );
  await h.openTab(t, 'Talk');
  await h.tap(t, 'admin-conv-tile-c1');
  await h.go(t);
  return h;
}

void main() {
  setUpAll(loadAppFont);
  testWidgets('look 01: one back arrow, and the bottom buttons stay', (
    WidgetTester t,
  ) async {
    final h = await openChat(t);
    expect(
      find
          .byWidgetPredicate((w) => '${w.runtimeType}' == 'SisBackButton')
          .hitTestable(),
      findsOneWidget,
    );
    final bar = t.getRect(k('admin-bottom-bar'));
    expect(
      bar.top,
      greaterThanOrEqualTo(t.getRect(k('admin-composer-c1')).bottom - 0.5),
    );
    expect(
      find
          .descendant(
            of: k('admin-bottom-bar'),
            matching: find.text('Questions'),
          )
          .hitTestable(),
      findsOneWidget,
    );
    await h.close(t);
  });

  testWidgets('look 02: the back button is round', (WidgetTester t) async {
    final h = await openChat(t);
    final round = t
        .widgetList<DecoratedBox>(
          find.descendant(
            of: k('admin-talk-back'),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((w) => w.decoration)
        .whereType<BoxDecoration>();
    expect(round.any((d) => d.shape == BoxShape.circle), isTrue);
    await h.close(t);
  });

  testWidgets(
    'look 03: at the top the name, the connection sign and a grey menu',
    (WidgetTester t) async {
      final h = await openChat(t);
      for (final key in [
        'admin-talk-title',
        'admin-conn-cloud',
        'grey-talk-menu',
      ]) {
        expect(t.getRect(k(key)).bottom, lessThanOrEqualTo(56), reason: key);
      }
      expect(
        find.descendant(
          of: k('admin-talk-title'),
          matching: find.text('Topic'),
        ),
        findsOneWidget,
      );
      expect(iconColor(t, 'grey-talk-menu'), quiet);
      await h.close(t);
    },
  );

  testWidgets('look 05: a line above the writing box and a round field', (
    WidgetTester t,
  ) async {
    final h = await openChat(t);
    final lines = t
        .widgetList<DecoratedBox>(
          find.descendant(
            of: k('admin-composer-c1'),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((w) => w.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.border)
        .whereType<Border>();
    expect(
      lines.any((b) => b.top.width > 0 && b.top.style == BorderStyle.solid),
      isTrue,
      reason: 'the line',
    );
    final d = t
        .widget<InputDecorator>(
          find.descendant(
            of: k('admin-talk-input'),
            matching: find.byType(InputDecorator),
          ),
        )
        .decoration;
    final b = d.enabledBorder ?? d.border;
    expect(
      (b! as OutlineInputBorder).borderRadius.topLeft.x,
      greaterThanOrEqualTo(12),
      reason: 'round',
    );
    await h.close(t);
  });

  testWidgets('look 06: a grey microphone only while the field is empty', (
    WidgetTester t,
  ) async {
    final h = await openChat(t);
    expect(iconColor(t, 'grey-talk-voice'), quiet);
    await h.type(t, 'x');
    expect(k('grey-talk-voice'), findsNothing);
    await h.type(t, '');
    expect(k('grey-talk-voice'), findsOneWidget);
    await h.close(t);
  });

  testWidgets('look 07: a copper Send button with an arrow up', (
    WidgetTester t,
  ) async {
    final h = await openChat(t);
    final fill = t
        .widget<Material>(
          find
              .descendant(
                of: k('admin-talk-send'),
                matching: find.byType(Material),
              )
              .first,
        )
        .color;
    expect(fill, copper);
    expect(
      t
          .widget<Icon>(
            find.descendant(
              of: k('admin-talk-send'),
              matching: find.byType(Icon),
            ),
          )
          .icon,
      Icons.arrow_upward_rounded,
    );
    await h.close(t);
  });

  testWidgets(
    'look 09, 11: my message is copper with one small corner, its time in full colour',
    (WidgetTester t) async {
      final h = await openChat(t);
      final d = card(t, 'admin-msg-o1');
      for (final c in (d.gradient! as LinearGradient).colors) {
        expect(c.r > c.g && c.g > c.b, isTrue, reason: 'copper: $c');
      }
      final r = d.borderRadius! as BorderRadius;
      expect(r.bottomRight.x, lessThan(r.bottomLeft.x));
      expect(r.topRight.x, r.topLeft.x);
      final time = textColor(t, 'admin-msg-o1', ':');
      expect(time, textColor(t, 'admin-msg-o1', 'mine'));
      expect(time!.a, 1);
      await h.close(t);
    },
  );

  testWidgets('look 10: a message to me has a thin outline', (
    WidgetTester t,
  ) async {
    final h = await openChat(t);
    final d = card(t, 'admin-msg-m1');
    final b = d.border! as Border;
    expect(d.gradient, isNull);
    expect(b.top.width, inInclusiveRange(1, 2));
    expect(b.top.color.a, greaterThan(0));
    await h.close(t);
  });

  for (final letters in [1.0, 2.0]) {
    testWidgets(
      'look 17, letters $letters: at rest the newest message stands whole above the writing area (glass, Mock-M-00017 v2, m-3211)',
      (WidgetTester t) async {
        t.platformDispatcher.textScaleFactorTestValue = letters;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(t.view.resetViewInsets);
        final h = await openLongChat(t);

        void above(String when) {
          final msg = t.getRect(k('admin-msg-x29'));
          final area = t.getRect(k('admin-composer-c1'));
          expect(
            msg.bottom,
            lessThanOrEqualTo(area.top + 0.5),
            reason: '$when: the newest message ends above the writing area',
          );
          expect(
            msg.bottom,
            greaterThan(area.top - 40),
            reason: '$when: setup: it is the row next to the writing area',
          );
          expect(
            msg.top,
            greaterThanOrEqualTo(0),
            reason: '$when: it is whole',
          );
        }

        above('at rest');
        t.view.viewInsets = FakeViewPadding(
          bottom: 250 * t.view.devicePixelRatio,
        );
        await h.go(t);
        expect(
          t.getRect(k('admin-composer-c1')).bottom,
          lessThanOrEqualTo(
            t.view.physicalSize.height / t.view.devicePixelRatio - 250 + 0.5,
          ),
        );
        above('keyboard up');
        t.view.viewInsets = FakeViewPadding.zero;
        await h.go(t);
        above('keyboard down again');
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );

    testWidgets(
      'look 17, letters $letters: scrolled up, messages pass under the glass writing area (Mock-M-00017 v2, m-3211)',
      (WidgetTester t) async {
        t.platformDispatcher.textScaleFactorTestValue = letters;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(t.view.resetViewInsets);
        final h = await openChat(t);
        final list = find
            .ancestor(of: k('admin-msg-m1'), matching: find.byType(Scrollable))
            .first;
        final top = t.getRect(k('admin-composer-c1')).top + 1;
        await t.drag(list, const Offset(0, 120));
        await h.go(t);
        final before = await drawnBelow(t, top);
        final was = t.getRect(k('admin-msg-m1')).top;
        await t.drag(list, const Offset(0, 60));
        await h.go(t);
        expect(
          t.getRect(k('admin-msg-m1')).top,
          greaterThan(was),
          reason: 'setup: the chat moved',
        );
        expect(
          listEquals(await drawnBelow(t, top), before),
          isFalse,
          reason: 'the chat shows through the writing area',
        );
        await h.close(t);
      },
    );
  }

  testWidgets(
    'look 18, 31: a mock card has a border, no glow, and room under Open mock',
    (WidgetTester t) async {
      final h = await openChat(t);
      final d = card(t, 'admin-mock-row-f1');
      expect((d.border! as Border).top.width, greaterThan(0));
      expect(d.boxShadow ?? const [], isEmpty);
      final number = find
          .descendant(
            of: k('admin-mock-row-f1'),
            matching: find.textContaining('00005'),
          )
          .first;
      expect(
        t.getRect(number).top - t.getRect(k('admin-mock-open-f1')).bottom,
        greaterThanOrEqualTo(8),
      );
      await h.close(t);
    },
  );

  testWidgets(
    'look 19: a number such as Q-M-00109 is never cut over two lines',
    (WidgetTester t) async {
      final h = await openChat(t);
      final list = find
          .ancestor(of: k('admin-msg-m1'), matching: find.byType(Scrollable))
          .first;
      await t.drag(list, const Offset(0, 250));
      await h.go(t);
      var wrapped = 0;
      for (var n = 5; n <= 9; n++) {
        final p = t.renderObject<RenderParagraph>(
          find
              .descendant(
                of: k('admin-msg-n$n'),
                matching: find.byType(RichText),
              )
              .first,
        );
        final text = p.text.toPlainText();
        final at = text.indexOf(RegExp('Q.M.00109'));
        expect(at, greaterThan(0), reason: text);
        final boxes = p.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + 9),
        );
        expect(
          {for (final b in boxes) b.top.round()},
          hasLength(1),
          reason: text,
        );
        if (boxes.first.top > 5) wrapped++;
      }
      expect(
        wrapped,
        greaterThan(0),
        reason: 'setup: some wrap before the number',
      );
      await h.close(t);
    },
  );
}
