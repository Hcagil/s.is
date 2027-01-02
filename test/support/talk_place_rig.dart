import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import 'attach_flow.dart' show tick;
import 'crop_fakes.dart' show png;
import 'mock_list_host.dart';

/// Generates a long paragraph of about 35 plain words.
String longText(String id, int paragraphs) {
  final buffer = StringBuffer('Start of $id.');
  for (var i = 0; i < paragraphs; i++) {
    buffer.writeln();
    buffer.writeln();
    buffer.write('Part ${i + 1} of $id');
    buffer.write(
      ' weather garden kitchen table chair window door tree sun moon star sky cloud rain',
    );
  }
  return buffer.toString();
}

/// Creates a talk line admin item similar to the one used in tests.
AdminItem saysLine(
  String id,
  int at, {
  String from = 'manager',
  String? text,
  int seq = 2,
}) {
  return AdminItem(
    id: 'm:$id',
    kind: 'talk',
    seq: seq,
    removed: false,
    fields: {
      'id': id,
      'at': at,
      'from': from,
      'text': text ?? longText(id, 4),
      'conv': 'c1',
    },
  );
}

const inTalk = 'on the Talk page';
const overMock = 'in the box over a mock';

/// Helper to drive the Talk conversation in tests.
class TalkPlaceRig {
  TalkPlaceRig(this.place, {MockListHost? host})
    : h = host ?? MockListHost(photoIds: const ['p0']);

  final String place;
  final MockListHost h;
  int _row = 1;
  final List<AdminItem> sent = [];

  Future<void> open(WidgetTester t, List<AdminItem> items) async {
    await h.openPanels(t);
    await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
    await arrive(t, items);
    await enter(t);
  }

  Future<void> enter(WidgetTester t) async {
    if (place == inTalk) {
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
    } else if (place == overMock) {
      await h.openTab(t, 'Mock');
      await h.openMockChat(t, 'f1');
    }
    await h.go(t);
  }

  Future<void> arrive(
    WidgetTester t,
    List<AdminItem> items, {
    List<AdminItem> files = const [],
  }) async {
    _row++;
    sent.addAll(items);
    h.repo.fetchQueue = [
      [deltaRow(_row, _row, cursor: 5 + _row, items: items, files: files)],
    ];
    await t.runAsync(
      () => h.container.read(adminPanelsProvider.notifier).refresh(),
    );
    await h.go(t);
  }

  Future<void> refreshAll(WidgetTester t) async {
    _row++;
    h.repo.fetchQueue = [
      [
        snapRow(
          _row,
          _row,
          snapId: 's$_row',
          cursor: 5 + _row,
          items: [...h.items, ...sent],
        ),
      ],
    ];
    await t.runAsync(
      () => h.container.read(adminPanelsProvider.notifier).refresh(),
    );
    await h.go(t);
  }

  Future<String> sendPhoto(
    WidgetTester t,
    int w,
    int hgt, {
    String caption = 'A caption for the picture',
  }) async {
    final bytes = (await t.runAsync(() => png(w, hgt)))!;
    h.gallery.loadResults['p0'] = PickedImage(
      bytes: bytes,
      contentType: 'image/png',
      extension: 'png',
      preview: bytes,
    );
    await h.type(t, caption);
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0']);
    await h.tap(t, 'sheet-send');
    await h.go(t, 20);
    return 'admin-file-bubble-u${h.fileMessages.last['fileId']}';
  }

  void forgetPictures() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Finder get textRows => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('admin-msg-'),
    skipOffstage: false,
  );

  ScrollPosition position(WidgetTester t) =>
      Scrollable.of(textRows.evaluate().first).position;

  Rect view(WidgetTester t) {
    final box =
        position(t).context.storageContext.findRenderObject() as RenderBox;
    final topLeft = box.localToGlobal(Offset.zero);
    // the list runs behind the message box: what he sees ends at its top
    final input = find.byKey(const ValueKey('admin-talk-input'));
    final rect = topLeft & box.size;
    return Rect.fromLTRB(
      rect.left,
      rect.top,
      rect.right,
      [
        rect.bottom,
        t.getTopLeft(input.last).dy,
        for (final e
            in find.byKey(const ValueKey('admin-talk-about')).evaluate())
          (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
      ].reduce(math.min),
    );
  }

  Map<String, double> tops(WidgetTester t) {
    final map = <String, double>{};
    for (final e in textRows.evaluate()) {
      final key = (e.widget.key as ValueKey<String>).value;
      final box = e.renderObject! as RenderBox;
      map[key] = box.localToGlobal(Offset.zero).dy;
    }
    return map;
  }

  Rect? rectOf(WidgetTester t, String key) {
    final finder = find.byKey(ValueKey(key), skipOffstage: false);
    if (finder.evaluate().isEmpty) return null;
    final box = finder.evaluate().first.renderObject! as RenderBox;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  Map<String, double> reading(WidgetTester t) {
    final viewRect = view(t);
    final result = <String, double>{};
    for (final e in textRows.evaluate()) {
      final key = (e.widget.key as ValueKey<String>).value;
      final box = e.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.overlaps(viewRect) &&
          math.min(rect.bottom, viewRect.bottom) -
                  math.max(rect.top, viewRect.top) >
              1) {
        result[key] = rect.top;
      }
    }
    return result;
  }
}

/// Logs drag measurements.
class DragLog {
  DragLog(this.rig, this.photoKey);

  final TalkPlaceRig rig;
  final String? photoKey;
  final List<String> jumps = [];
  double worst = 0;
  int steps = 0;
  int pastPhoto = 0;
  Future<void> measure(
    WidgetTester t,
    double finger,
    Future<void> Function() act,
  ) async {
    final before = rig.tops(t);
    final beforePixels = rig.position(t).pixels;
    final beforeMax = rig.position(t).maxScrollExtent;
    final beforePhoto = photoKey == null ? null : rig.rectOf(t, photoKey!);
    await act();
    await rig.h.go(t, 1);
    final after = rig.tops(t);
    final afterPixels = rig.position(t).pixels;
    final afterMax = rig.position(t).maxScrollExtent;
    final afterPhoto = photoKey == null ? null : rig.rectOf(t, photoKey!);
    steps++;
    double extra = 0;
    for (final key in before.keys) {
      // A row that was thrown away has no place to compare.
      if (!after.containsKey(key)) continue;
      final moved = after[key]! - before[key]!;
      final low = math.min(0.0, finger) - 1;
      final high = math.max(0.0, finger) + 1;
      final candidate = moved > high
          ? moved - finger
          : moved < low
          ? moved - finger
          : 0.0;
      if (candidate.abs() > extra.abs()) extra = candidate;
    }
    if ((beforePhoto == null) != (afterPhoto == null)) pastPhoto++;
    if (extra != 0) {
      if (extra.abs() > worst) worst = extra.abs();
      jumps.add(
        'step $steps finger ${finger.toStringAsFixed(1)} content jumped ${extra.toStringAsFixed(1)} px; pixels ${beforePixels.toStringAsFixed(1)}->${afterPixels.toStringAsFixed(1)}; max ${beforeMax.toStringAsFixed(1)}->${afterMax.toStringAsFixed(1)}; photo height ${beforePhoto?.height.toStringAsFixed(1) ?? 'gone'}->${afterPhoto?.height.toStringAsFixed(1) ?? 'gone'}',
      );
    }
  }

  /// The first place from the top where a finger reaches the list itself:
  /// the header may lie over it.
  double _freeTop(WidgetTester t, Rect area) {
    final list = rig.position(t).context.storageContext.findRenderObject();
    for (double y = area.top + 5; y < area.bottom; y += 5) {
      final hit = t.hitTestOnBinding(Offset(area.center.dx, y));
      if (hit.path.any((e) => e.target == list)) return y;
    }
    fail('setup: no free place to start the drag');
  }

  Future<void> drag(
    WidgetTester t,
    double total, {
    double step = 8,
    bool Function()? until,
  }) async {
    if (rig.view(t).height < 150) fail('setup: the list is high enough');
    final sign = total > 0 ? 1.0 : -1.0;
    var moved = 0.0;
    while (moved < total.abs() && !(until?.call() ?? false)) {
      final area = rig.view(t).deflate(15);
      var at = Offset(
        area.center.dx,
        total > 0 ? _freeTop(t, area) : area.bottom - 5,
      );
      final g = await t.startGesture(at);
      Future<void> move(double by) async {
        at += Offset(0, by * sign);
        return measure(t, by * sign, () => g.moveBy(Offset(0, by * sign)));
      }

      await move(20);
      while (moved < total.abs() &&
          !(until?.call() ?? false) &&
          area.contains(at + Offset(0, step * sign))) {
        await move(step);
        moved += step;
      }
      await measure(t, 0, g.up);
      await rig.h.go(t, 2);
    }
  }

  String get report => jumps.isEmpty
      ? 'no jump in $steps steps'
      : '${jumps.length} jumps, worst ${worst.toStringAsFixed(1)} px\n${jumps.join('\n')}';
}

Map<String, double> movedBy(
  Map<String, double> before,
  Map<String, double> after,
) {
  final result = <String, double>{};
  for (final key in before.keys) {
    result[key] = (after[key] ?? double.infinity) - before[key]!;
  }
  return result;
}
