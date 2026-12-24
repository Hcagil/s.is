import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../../support/file_fakes.dart';
import '../../support/video_chat.dart';
import '../../support/voice_fakes.dart';
import '../../support/held_send_chat.dart' hide me;
import '../../support/fakes.dart';

import 'package:sis/core/failure.dart';

import '../../support/sis_ui.dart';

String _composerFieldText(WidgetTester t) {
  final finder = find.descendant(
    of: byKey('composer-field'),
    matching: find.byType(TextField),
  );
  if (finder.evaluate().isNotEmpty) {
    return t.widget<TextField>(finder).controller!.text;
  }
  return t.widget<TextField>(byKey('composer-field')).controller!.text;
}

void main() {
  testWidgets(
    'a refused text returned during dictation is not overwritten by more words or by Cancel',
    (WidgetTester t) async {
      final devices = DeviceFilesFake();
      final repo = FileRepoFake(devices: devices);
      final dict = DictationFake();
      final chat = HeldSendChat();
      final container = await pumpVideoChat(
        t,
        chat,
        repo: repo,
        devices: devices,
        extra: voiceOverrides(recorder: VoiceRecorderFake(), dictation: dict),
      );

      // Send initial text
      await t.enterText(byKey('composer-field'), 'one');
      await frames(t);
      await t.tap(byKey('composer-send'));
      await frames(t);
      expect(chat.asked, hasLength(1));

      // Start locked dictation
      await t.tap(byKey('composer-voice'));
      await frames(t);
      expect(byKey('voice-mode-dictation'), findsOneWidget);

      // Lock: start gesture at center, pump 200ms, move up 8 times
      final g = await t.startGesture(t.getCenter(byKey('composer-voice')));
      await t.pump(const Duration(milliseconds: 200));
      await frames(t);
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(0, -10));
        await t.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await frames(t);
      expect(container.read(voiceCaptureProvider).phase, VoicePhase.locked);

      // Dictate first text
      dict.hear('dictated');
      await frames(t);

      // Refuse the send
      chat.fail(0, const DeniedFailure());
      await frames(t);
      expect(
        _composerFieldText(t),
        contains('one'),
        reason: 'the refused text is back',
      );

      // Dictate more words
      dict.hear('dictated more');
      await frames(t);
      expect(
        _composerFieldText(t),
        contains('one'),
        reason: 'more dictated words do not overwrite it',
      );
      expect(_composerFieldText(t), contains('dictated more'));

      // Cancel dictation
      await t.tap(byKey('voice-cancel'));
      await frames(t);
      // The box may keep the line break that separated the dictated words.
      expect(
        _composerFieldText(t).trim(),
        'one',
        reason: 'Cancel drops only the dictated words',
      );

      await noticeGone(t);
    },
  );
}
