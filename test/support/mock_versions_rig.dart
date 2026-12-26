import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'question_links_rig.dart';
import 'shown_ids.dart';

/// 16 December 2026 is the day of the messages; 17 the day after. Local time.
DateTime dec(int day, int h, int m) => DateTime(2026, 12, day, h, m);

/// The phone is linked, but nothing can be fetched: no internet.
class NoNetRepository extends FakeAdminRepository {
  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async =>
      const Err(NetworkFailure('x'));
}

/// The versions of one made-up mock in a chat, sent as the computer sends
/// them: the file rides inside its message.
class MockVersionsRig {
  final r = LinksRig();
  int _seq = 1;

  void at(int day, int h, int m) => r.q.now = dec(day, h, m);

  /// The empty chat is open at this time; [kept]: the cards the phone already
  /// has, as it stores them.
  Future<void> start(
    WidgetTester t,
    int day,
    int h,
    int m, {
    List<Map<String, Object?>> kept = const [],
  }) async {
    r.setUp();
    await r.files.save([for (final k in kept) AdminFileEntry.fromJson(k)!]);
    at(day, h, m);
    r.load([convOf('c1')]);
    r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await r.open(t, size: const Size(411, 2400));
    await r.talk(t, 'c1');
  }

  Map<String, Object?> _message(
    int n,
    DateTime when,
    String text, [
    Map<String, Object?>? file,
  ]) {
    final second = when.millisecondsSinceEpoch ~/ 1000;
    return {
      'id': 'm:m-$n',
      'kind': 'talk',
      'seq': ++_seq,
      'removed': false,
      'fields': {
        'id': 'm-$n',
        'at': second,
        'sent': second,
        'from': 'manager',
        'source': 'say',
        'text': text,
        're': null,
        'decision': null,
        'conv': 'c1',
        'seq': n,
        'file': ?file,
      },
    };
  }

  Map<String, Object?> words(int n, int h, int m) =>
      _message(n, dec(16, h, m), 'words $n');

  /// Version 1 is message m-2 (17:46), 2 is m-4 (23:17), 3 is m-6 (23:50).
  Map<String, Object?> version(int v, {bool file = true}) {
    final when = [dec(16, 17, 46), dec(16, 23, 17), dec(16, 23, 50)][v - 1];
    final pointer = {
      ...testPointer(
        path: '$linksBridge/${'$v' * 32}',
        name: 'mock.zip',
        mime: 'application/zip',
        conv: 'c1',
        exp: when.millisecondsSinceEpoch ~/ 1000 + 604800,
      ).toJson(),
      'kind': 'file',
      'v': 1,
      'view': 'preview',
      'mock': 5,
      'mockName': 'Login screen',
      'version': v,
    };
    return _message(
      2 * v,
      when,
      'Mock-M-00005: Login screen\n\nCaption $v',
      file ? pointer : null,
    );
  }

  /// The computer sends a change, read by the app's own parser.
  Future<void> computer(
    WidgetTester t,
    List<Map<String, Object?>> items,
  ) async {
    final n = r.q.nextRow++;
    final message = parseDown(
      jsonEncode({'t': 'items', 'cursor': 10 + n, 'items': items}),
    );
    expect(message, isNotNull, reason: 'setup: the app can read it');
    r.q.repo.fetchQueue = [
      [AdminRow(id: n, epoch: 1, seq: n, message: message!)],
    ];
    await r.q.container.read(adminPanelsProvider.notifier).refresh();
    await r.go(t);
  }

  /// The app is killed and opened again on the same phone; [offline]: without
  /// internet.
  Future<void> restart(WidgetTester t, {bool offline = false}) async {
    if (offline) r.q.repo = NoNetRepository();
    await r.q.restart(t, size: const Size(411, 2400), killed: true);
    await r.talk(t, 'c1');
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    r.q.container.dispose();
  }

  /// How often the name of the mock is written on the page.
  int names() => find
      .textContaining(shownId('Mock-M-00005: Login screen'), findRichText: true)
      .evaluate()
      .length;

  /// What stands between two texts of the conversation, from top to bottom;
  /// [to] null: until the message box.
  List<String> between(WidgetTester t, String from, String? to) {
    final all = [
      for (final e in find.byType(RichText).evaluate())
        (
          y: (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
          text: (e.widget as RichText).text.toPlainText().trim(),
          dayLine: _isDayLine(e),
        ),
    ]..sort((a, b) => a.y.compareTo(b.y));
    double yOf(String text) {
      final found = all.where((x) => x.text == text);
      expect(found, hasLength(1), reason: 'setup: "$text" is there once');
      return found.single.y;
    }

    final top = yOf(from);
    final end = to == null ? t.getTopLeft(byK('admin-talk-input')).dy : yOf(to);
    return [
      for (final x in all)
        if (x.y > top && x.y < end) ?_word(x.text, dayLine: x.dayLine),
    ];
  }

  bool _isDayLine(Element e) {
    bool result = false;
    e.visitAncestorElements((ancestor) {
      if (ancestor.widget.key is ValueKey<String>) {
        final key = ancestor.widget.key as ValueKey<String>;
        if (key.value.startsWith('admin-day-')) {
          result = true;
          return false;
        }
      }
      return true;
    });
    return result;
  }

  String? _word(String text, {required bool dayLine}) {
    if (dayLine) return 'day line';
    if (text == 'Open mock') return 'card';
    if (text == 'Replaced by a newer version') return 'replaced';
    if (text.startsWith('Download failed')) return 'failed';
    if (['17:46', '23:17', '23:50'].contains(text)) return text;
    return RegExp(r'Caption \d').stringMatch(text);
  }
}
