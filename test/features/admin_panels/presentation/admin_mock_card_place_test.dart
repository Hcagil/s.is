import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_versions_rig.dart';

final h = MockVersionsRig();

/// The chat as the computer has it: version 1, words, version 2, words.
List<Map<String, Object?>> chat({bool file = true}) => [
  h.words(1, 17, 0),
  h.version(1, file: file),
  h.words(3, 18, 0),
  h.version(2, file: file),
  h.words(5, 23, 43),
];

/// Both versions stand at their own message, nothing follows the newest one.
void expectOwnPlaces(WidgetTester t) {
  expect(
    h.between(t, 'words 1', 'words 3'),
    unorderedEquals(['Caption 1', 'card', 'replaced', '17:46']),
    reason: 'version 1 at its own message, marked',
  );
  expect(
    h.between(t, 'words 3', 'words 5'),
    unorderedEquals(['Caption 2', 'card', '23:17']),
    reason: 'version 2 at its own message',
  );
  expect(
    h.between(t, 'words 5', null),
    isEmpty,
    reason: 'nothing after the newest message',
  );
}

void main() {
  testWidgets('control: a mock that arrives at once is at its message', (
    t,
  ) async {
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.words(1, 17, 0), h.version(1), h.words(3, 18, 0)]);
    expect(
      h.between(t, 'words 1', 'words 3'),
      unorderedEquals(['Caption 1', 'card', '17:46']),
    );
    expect(h.between(t, 'words 3', null), isEmpty);
    await h.close(t);
  });

  testWidgets('a new version leaves the old card at its place, marked', (
    t,
  ) async {
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.words(1, 17, 0), h.version(1), h.words(3, 18, 0)]);
    h.at(16, 23, 17);
    await h.computer(t, [h.version(2)]);
    h.at(16, 23, 43);
    await h.computer(t, [h.words(5, 23, 43)]);
    expectOwnPlaces(t);
    await h.close(t);
  });

  testWidgets('three versions: each card at its own message', (t) async {
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.words(1, 17, 0), h.version(1), h.words(3, 18, 0)]);
    h.at(16, 23, 17);
    await h.computer(t, [h.version(2)]);
    h.at(16, 23, 43);
    await h.computer(t, [h.words(5, 23, 43)]);
    h.at(16, 23, 50);
    await h.computer(t, [h.version(3)]);
    expect(
      h.between(t, 'words 1', 'words 3'),
      unorderedEquals(['Caption 1', 'card', 'replaced', '17:46']),
    );
    expect(
      h.between(t, 'words 3', 'words 5'),
      unorderedEquals(['Caption 2', 'card', 'replaced', '23:17']),
    );
    expect(
      h.between(t, 'words 5', null),
      unorderedEquals(['Caption 3', 'card', '23:50']),
    );
    await h.close(t);
  });

  testWidgets('both versions reach the phone the next day: at their messages', (
    t,
  ) async {
    await h.start(t, 17, 0, 30);
    await h.computer(t, chat());
    expectOwnPlaces(t);
    await h.close(t);
  });

  testWidgets(
    'the new version reaches the phone the next day: at its message',
    (t) async {
      await h.start(t, 16, 17, 46);
      await h.computer(t, [h.words(1, 17, 0), h.version(1), h.words(3, 18, 0)]);
      h.at(17, 0, 30);
      await h.computer(t, [h.version(2), h.words(5, 23, 43)]);
      expectOwnPlaces(t);
      await h.close(t);
    },
  );

  for (final offline in [false, true]) {
    testWidgets(
      'after a restart${offline ? ' without internet' : ''}: at their messages',
      (t) async {
        await h.start(t, 17, 0, 30);
        await h.computer(t, chat());
        h.at(17, 9, 0);
        await h.restart(t, offline: offline);
        expectOwnPlaces(t);
        await h.close(t);
      },
    );
  }

  testWidgets('an older version that is loaded later is at its old message', (
    t,
  ) async {
    await h.start(t, 17, 0, 30);
    await h.computer(t, [
      h.words(1, 17, 0),
      h.words(3, 18, 0),
      h.version(2),
      h.words(5, 23, 43),
    ]);
    await h.computer(t, [h.version(1)]);
    expectOwnPlaces(t);
    await h.close(t);
  });

  testWidgets('a version that could not be downloaded is at its message', (
    t,
  ) async {
    await h.start(t, 17, 0, 30);
    h.r.transfer.receiveResult = const Err(NetworkFailure('x'));
    await h.computer(t, [h.words(1, 17, 0), h.version(1), h.words(3, 18, 0)]);
    expect(
      h.between(t, 'words 1', 'words 3'),
      unorderedEquals(['Caption 1', 'failed', '17:46']),
    );
    expect(h.between(t, 'words 3', null), isEmpty);
    await h.close(t);
  });

  testWidgets('cards the app put at the end before go back to their messages', (
    t,
  ) async {
    final late = dec(17, 0, 30).millisecondsSinceEpoch;
    Map<String, Object?> kept(int v, String state, String? path) => {
      'id': 'm:m-${2 * v}',
      'dir': 'down',
      'name': 'mock.zip',
      'size': 100,
      'state': state,
      'at': late,
      'conv': 'c1',
      'path': path,
      'view': 'preview',
      'mock': 5,
      'mockName': 'Login screen',
      'version': v,
      'seq': 2 * v + 1,
    };
    await h.start(
      t,
      17,
      9,
      0,
      kept: [kept(2, 'ready', '/tmp/in/a.zip'), kept(1, 'replaced', null)],
    );
    await h.computer(t, chat(file: false));
    expectOwnPlaces(t);
    await h.close(t);
  });

  testWidgets('a new version adds exactly one row', (t) async {
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.words(1, 17, 0), h.version(1), h.words(3, 18, 0)]);
    expect(h.names(), 1, reason: 'version 1 is one row');
    h.at(16, 23, 17);
    await h.computer(t, [h.version(2)]);
    expect(h.names(), 2, reason: 'version 2 adds one row');
    await h.close(t);
  });
}
