import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'question_links_rig.dart';

const askedId = 'Q-M-00001';

/// Reading a long conversation on the real pages.
class LinksReading {
  LinksReading(this.r);
  final LinksRig r;

  /// m[from]..m[to-1] of conversation c1; number [at] asks the question. One line each.
  List<AdminItem> messages(int to, {required int at, int from = 0}) => [
    for (var i = from; i < to; i++)
      says(
        'c1',
        'm$i',
        i == at ? 'Please decide $askedId' : 'line $i',
        at: 1000 + i,
        seq: 2 + i,
      ),
  ];

  /// Loads c1 (convOf('c1', topic: 'Colours', histAt: histAt)), [list] and the question r.q.q(askedId, conv: 'c1').
  void load(List<AdminItem> list, {int? histAt = 1}) {
    r.load([
      convOf('c1', topic: 'Colours', histAt: histAt),
      ...list,
      r.q.q(askedId, conv: 'c1'),
    ]);
  }

  /// Questions tab, the question, its Talk line. [onQuestion] runs while the question page is open.
  Future<void> fromQuestion(
    WidgetTester t, {
    Size size = const Size(411, 891),
    Future<void> Function()? onQuestion,
  }) async {
    await r.open(t, size: size);
    await r.q.openRow(t, askedId);
    await onQuestion?.call();
    // With big letters on a small screen the Talk line is below the fold.
    final line = byK('admin-question-conv-$askedId');
    for (var i = 0; i < 10 && t.getCenter(line).dy >= size.height - 1; i++) {
      await t.dragFrom(
        Offset(size.width / 2, size.height * 0.6),
        const Offset(0, -150),
      );
      await r.go(t);
    }
    await r.tapKey(t, 'admin-question-conv-$askedId');
    expect(
      byK('admin-talk-input'),
      findsOneWidget,
      reason: 'setup: the conversation is open',
    );
  }

  /// The same conversation from the Talk list.
  Future<void> fromList(
    WidgetTester t, {
    Size size = const Size(411, 891),
  }) async {
    await r.open(t, size: size);
    await r.talk(t, 'c1');
  }

  /// Upper edge of the message box.
  double boxTop(WidgetTester t) => t.getTopLeft(byK('admin-talk-input')).dy;

  /// Lower edge of the page's top bar: t.getBottomLeft(byK('admin-talk-back')).dy
  double barBottom(WidgetTester t) =>
      t.getBottomLeft(byK('admin-talk-back')).dy;

  /// The messages in view and their upper edge, from top to bottom. A message counts when its rect overlaps the area between barBottom and boxTop by more than 1 pixel.
  List<(String, double)> shown(WidgetTester t) {
    final matches = <(String, double)>[];
    final finder = find.byWidgetPredicate((w) {
      if (w.key is! ValueKey<String>) return false;
      final key = w.key as ValueKey<String>;
      return key.value.startsWith('admin-msg-');
    });
    for (final element in finder.evaluate()) {
      final key = (element.widget.key as ValueKey<String>).value;
      final id = key.substring('admin-msg-'.length);
      final rect = t.getRect(
        find.byElementPredicate((e) => identical(e, element)),
      );
      final top = rect.top;
      final bottom = rect.bottom;
      final overlap = math.min(bottom, boxTop(t)) - math.max(top, barBottom(t));
      if (overlap > 1) {
        matches.add((id, top));
      }
    }
    matches.sort((a, b) => a.$2.compareTo(b.$2));
    return matches;
  }

  List<String> ids(WidgetTester t) => [for (final (id, _) in shown(t)) id];

  /// Where message [id] sits, or null when it is not in view.
  double? topOf(WidgetTester t, String id) {
    final finder = byK('admin-msg-$id');
    if (finder.evaluate().isEmpty) return null;
    return t.getTopLeft(finder).dy;
  }

  /// Message [id] is wholly between the top bar and the message box.
  bool wholly(WidgetTester t, String id) {
    final finder = byK('admin-msg-$id');
    if (finder.evaluate().isEmpty) return false;
    final rect = t.getRect(finder);
    return rect.top >= barBottom(t) - 0.5 && rect.bottom <= boxTop(t) + 0.5;
  }

  /// Drags the messages by [dy] pixels (positive: to older ones) without a fling; no real waiting.
  Future<void> drag(WidgetTester t, double dy) async {
    final center = Offset(
      t.view.physicalSize.width / t.view.devicePixelRatio / 2,
      (barBottom(t) + boxTop(t)) / 2,
    );
    await t.dragFrom(center, Offset(0, dy));
    // The end of the list stretches under a drag; wait until it is still again.
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  /// A new message [id] from the other side arrives, the newest of all.
  Future<void> arrives(WidgetTester t, String id, {int at = 9000}) => r.change(
    t,
    items: [says('c1', id, 'new $id', at: at, seq: at)],
  );

  /// Drags with [dy] until message [id] is wholly in view, at most [tries] times.
  Future<void> dragTo(
    WidgetTester t,
    String id,
    double dy, {
    int tries = 60,
  }) async {
    for (var i = 0; i < tries; i++) {
      if (wholly(t, id)) break;
      await drag(t, dy);
    }
    expect(wholly(t, id), isTrue, reason: 'message $id can be reached');
  }
}
