import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_id_links.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show linkOpenerProvider;

import '../../../support/fakes.dart' show LinkOpenerFake;
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

import 'package:sis/core/failure.dart';

final r = LinksRig();
late LinkOpenerFake opener;

final strange = <String, String>{
  'empty': '',
  'a short number': 'Q-M-1',
  'small letters': 'q-m-00001',
  'a letter after the number': 'Q-M-00001x',
  'a letter before the number': 'xQ-M-00001',
  'two numbers': 'Q-M-00001,Mock-M-00005',
  'two unknown numbers': 'Q-M-00007,Q-M-00008',
  'a mock without a number': 'Mock-M-abc',
  'a file address': 'file:///etc/hosts',
  'an app address': 'intent://x#Intent;end',
  'a script': 'javascript:alert(1)',
  'a very long text': 'Q-M-${'1' * 5000}',
};

Future<void> show(WidgetTester t, String text) async {
  r.load(
    [convOf('c1'), says('c1', 'm1', text), r.q.q('Q-M-00001', conv: 'c1')],
    files: [mockFile('f1', 5, '1' * 32, version: 1)],
  );
  await r.open(t, size: const Size(411, 1200));
  await r.talk(t, 'c1');
}

void nothingOpened(WidgetTester t) {
  expect(t.takeException(), isNull, reason: 'no error');
  expect(
    byK('admin-bottom-bar').hitTestable(),
    findsOneWidget,
    reason: 'no page lies above',
  );
  expect(byK('admin-questions-back'), findsNothing, reason: 'no question page');
  expect(find.text('mock view'), findsNothing, reason: 'no mock');
  expect(
    byK('admin-talk-input').hitTestable(),
    findsOneWidget,
    reason: 'still the conversation',
  );
}

void main() {
  setUp(() {
    r.setUp();
    opener = LinkOpenerFake();
    r.q.extra = [...r.q.extra, linkOpenerProvider.overrideWithValue(opener)];
    r.q.rebuild();
  });

  // 1. Strange links
  for (final entry in strange.entries) {
    linksScene(r, 'a link to ${entry.key} opens nothing', (t) async {
      await show(t, 'See [these words](${entry.value}) please');
      expect(linksOnScreen(t), ['these words'], reason: 'setup: it is a link');
      await r.tapLink(t, 'these words', within: 'admin-msg-m1');
      nothingOpened(t);
      expect(opener.opened, isEmpty, reason: 'nothing leaves the app');
    }, semantics: false);
  }

  // 2. Ordinary web link
  linksScene(r, 'an ordinary web link goes to the browser as today', (t) async {
    await show(t, 'See [these words](https://example.com/a) please');
    expect(linksOnScreen(t), ['these words'], reason: 'setup: it is a link');
    await r.tapLink(t, 'these words', within: 'admin-msg-m1');
    nothingOpened(t);
    expect(opener.opened, [Uri.parse('https://example.com/a')]);
  }, semantics: false);

  // 3. Exact question number
  linksScene(r, 'control: the exact question number opens the question', (
    t,
  ) async {
    await show(t, 'See Q-M-00001 please');
    await r.tapLink(t, 'Q-M-00001', within: 'admin-msg-m1');
    expect(byK('admin-questions-back'), findsOneWidget);
    expect(opener.opened, isEmpty);
  }, semantics: false);

  // 4. Exact mock number
  linksScene(r, 'control: the exact mock number opens the mock', (t) async {
    r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await show(t, 'See Mock-M-00005 please');
    await r.tapLink(t, 'Mock-M-00005', within: 'admin-msg-m1');
    expect(find.text('mock view'), findsOneWidget);
    expect(opener.opened, isEmpty);
  }, semantics: false);

  // 5. isAdminId function
  test('only one exact number is an id', () {
    for (final id in ['Q-M-00001', 'Mock-M-00005']) {
      expect(isAdminId(id), isTrue, reason: id);
    }
    final badTargets = [
      ...strange.values,
      'Q-M-00001\n',
      ' Q-M-00001',
      'Q-M-00001 Q-M-00001',
      'https://example.com/Q-M-00001',
    ];
    for (final x in badTargets) {
      expect(isAdminId(x), isFalse, reason: 'target: $x');
    }
  });
}
