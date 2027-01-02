// Opening a chat posts the group summary again for the chats that still wait.
// Its time must stay the time the newest waiting message was sent: an old
// message must never look new.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/notifications/data/local_push_display.dart';

import '../../support/push_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Shade shade;
  late DiskPrefs disk;

  /// A fresh isolate: no in-memory copy of the preferences yet.
  void newIsolate() => SharedPreferences.resetStatic();

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    shade = Shade();
    disk = DiskPrefs();
    messenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      shade.handle,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      disk.handle,
    );
    newIsolate();
    await LocalPushDisplay.init();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      null,
    );
  });

  /// Helper that writes the waiting inbox for *member-a*.
  void waiting(List<(String, List<DateTime>)> chats) {
    final inbox = <Map<String, Object?>>[];
    for (final (c, times) in chats) {
      final lines = <Map<String, Object?>>[];
      for (final t in times) {
        lines.add({
          's': 'sender',
          'x': 'text',
          'a': t.millisecondsSinceEpoch,
          'm': 'msg-${t.millisecondsSinceEpoch}',
        });
      }
      inbox.add({
        'c': c,
        't': 'title',
        'g': false,
        'l': lines,
        'n': lines.length,
        'p': 0,
      });
    }
    disk.values['flutter.sis.push_inbox.member-a'] = jsonEncode(inbox);
  }

  /// Helper that checks the summary time.
  void expectSummaryTime(DateTime at) {
    final summary = shade.summaries.single;
    final platform = Map<String, Object?>.from(
      summary['platformSpecifics']! as Map,
    );
    expect(platform['when'], at.millisecondsSinceEpoch);
    expect(platform['showWhen'], isNot(false));
  }

  group('summary time', () {
    test(
      'opening another chat keeps the time of the message that still waits',
      () async {
        await LocalPushDisplay.forUser('member-a');
        final now = DateTime.now();
        final yesterday = now.subtract(const Duration(hours: 22));
        waiting([
          ('opened', [now]),
          ('other', [yesterday]),
        ]);

        SharedPreferences.resetStatic();
        await LocalPushDisplay.clear('opened');

        expectSummaryTime(yesterday);
      },
    );

    test(
      'of several waiting chats the newest message counts, whatever the order',
      () async {
        await LocalPushDisplay.forUser('member-a');
        final now = DateTime.now();
        final yesterday = now.subtract(const Duration(hours: 22));
        final older = now.subtract(const Duration(hours: 30));
        waiting([
          ('opened', [now]),
          ('c2', [yesterday]),
          ('c3', [older]),
        ]);

        SharedPreferences.resetStatic();
        await LocalPushDisplay.clear('opened');

        expectSummaryTime(yesterday);
      },
    );

    test('within a chat the newest line counts', () async {
      await LocalPushDisplay.forUser('member-a');
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(hours: 22));
      final oldest = now.subtract(const Duration(hours: 40));
      waiting([
        ('opened', [now]),
        ('c2', [yesterday, oldest]),
      ]);

      SharedPreferences.resetStatic();
      await LocalPushDisplay.clear('opened');

      expectSummaryTime(yesterday);
    });

    test(
      'opening a chat that has nothing waiting changes no time either',
      () async {
        await LocalPushDisplay.forUser('member-a');
        final yesterday = DateTime.now().subtract(const Duration(hours: 22));
        waiting([
          ('c2', [yesterday]),
        ]);

        SharedPreferences.resetStatic();
        await LocalPushDisplay.clear('opened');

        expectSummaryTime(yesterday);
      },
    );
  });
}
