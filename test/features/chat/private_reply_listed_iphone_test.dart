import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/stays_private_rig.dart';
import 'private_reply_listed_no_mark_test.dart' show start;

/// On iPhone the notification side keeps its own list of private chats (app group);
/// shared_preferences is another store there. The question "is this chat listed?"
/// asks the channel 'sis/notifications', method 'privateChats': the list as JSON
/// text, or null when there is none.

void main() {
  const channel = MethodChannel('sis/notifications');
  late int asked;

  void phone(TargetPlatform platform, Object? Function() answer) {
    debugDefaultTargetPlatformOverride = platform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          if (call.method != 'privateChats') return null;
          asked++;
          return answer();
        });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
  }

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    asked = 0;
  });

  void expectKept(Rig a) {
    expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
    expect(a.enc.sends, isEmpty);
    expect(a.queued('c1'), isEmpty);
    expect(a.draft('c1'), 'on my way');
    expect(a.notice('c1'), isNotNull);
  }

  for (final (name, answer) in plainAnswers) {
    test(
      'iPhone, listed only on the notification side, $name: nothing plain, marked',
      () async {
        phone(TargetPlatform.iOS, () => '["c1"]');
        final (a, mark) = await start(list: '[]', answer: answer);
        expectKept(a);
        expect((await mark.heldSince('c1'))?.year, 9999);
      },
    );

    for (final bad in ['not json', '{}', '7']) {
      test(
        'iPhone, the list is unreadable ($bad), $name: nothing sent',
        () async {
          phone(TargetPlatform.iOS, () => bad);
          final (a, _) = await start(list: '[]', answer: answer);
          expectKept(a);
        },
      );
    }

    test('iPhone, the list cannot be asked, $name: nothing sent', () async {
      phone(TargetPlatform.iOS, () => throw PlatformException(code: 'x'));
      final (a, _) = await start(list: '[]', answer: answer);
      expectKept(a);
    });

    for (final list in [null, '[]', '["*","other"]']) {
      test('iPhone, not listed ($list), $name: goes plain as today', () async {
        phone(TargetPlatform.iOS, () => list);
        final (a, mark) = await start(list: '[]', answer: answer);
        expect(a.chat.sent.single.body, 'on my way');
        expect(a.enc.sends, isEmpty);
        expect(await mark.heldSince('c1'), isNull);
        expect(
          asked,
          greaterThan(0),
          reason: 'the notification side was never asked',
        );
      });
    }

    test('Android, listed, $name: kept, the channel is never asked', () async {
      phone(TargetPlatform.android, () => null);
      final (a, _) = await start(list: '["c1"]', answer: answer);
      expectKept(a);
      expect(asked, 0);
    });
  }

  test(
    'iPhone, the list cannot be asked, the partner has keys: nothing sent',
    () async {
      phone(TargetPlatform.iOS, () => throw PlatformException(code: 'x'));
      final (a, _) = await start(list: '[]');
      expectKept(a);
    },
  );
}
