import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/l10n.dart';

const about = {'mock': 5, 'name': 'Tag back', 'version': 3};

/// The chat opened inside the mock [mock] (row f1).
Future<MockListHost> chatOf(WidgetTester t, AdminItem mock) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [mock]);
  await h.openTab(t, 'Mock');
  await h.openMockChat(t, 'f1');
  return h;
}

/// The chip's x, by the words a screen reader says.
Future<void> tapX(WidgetTester t, MockListHost h) async {
  await t.tap(find.byTooltip('Send without Tag back'));
  await h.go(t);
}

/// An owner message as the computer sends it back.
AdminItem ownMessage(int seq, String id, String text, {Object? about}) =>
    AdminItem(
      id: 'm:$id',
      kind: 'talk',
      seq: seq,
      removed: false,
      fields: {
        'id': id,
        'at': 1000,
        'from': 'owner',
        'text': text,
        'conv': 'c1',
        'about': ?about,
      },
    );

void main() {
  // Test A
  testWidgets('points 1 to 3: the chip names the mock, the text carries it', (
    t,
  ) async {
    final h = await chatOf(t, mockItem('f1', 5, version: 3));
    expect(aboutChip, findsOneWidget);
    expect(find.text('About Tag back'), findsOneWidget);
    expect(
      find.text('\u00a0v3\u00a0\u00b7\u00a0Mock\u2011M\u201100005'),
      findsOneWidget,
    );
    expect(
      t.getBottomLeft(aboutChip).dy,
      lessThanOrEqualTo(t.getTopLeft(k('admin-talk-input')).dy + 1),
      reason: 'above the box',
    );
    await h.send(t, 'hello');
    expect(h.texts.single['text'], 'hello');
    expect(h.texts.single['about'], about);
    await h.close(t);
  });

  // Test B
  testWidgets('the chip stays after a send: the second text carries it too', (
    t,
  ) async {
    final h = await chatOf(t, mockItem('f1', 5, version: 3));
    await h.send(t, 'one');
    expect(aboutChip, findsOneWidget);
    await h.send(t, 'two');
    expect([for (final m in h.texts) m['about']], [about, about]);
    await h.close(t);
  });

  // Test C
  testWidgets('point 2: x removes the chip, the text then carries nothing', (
    t,
  ) async {
    final h = await chatOf(t, mockItem('f1', 5, version: 3));
    await tapX(t, h);
    expect(aboutChip, findsNothing);
    await h.send(t, 'hello');
    expect(h.texts.single['text'], 'hello');
    expect(h.texts.single.containsKey('about'), isFalse);
    await h.close(t);
  });

  // Test D
  testWidgets('a mock without a version: no v on the chip, no version sent', (
    t,
  ) async {
    final h = await chatOf(t, mockItem('f1', 5));
    expect(find.text('About Tag back'), findsOneWidget);
    expect(
      find.text('\u00a0\u00b7\u00a0Mock\u2011M\u201100005'),
      findsOneWidget,
    );
    await h.send(t, 'hello');
    expect(h.texts.single['about'], {'mock': 5, 'name': 'Tag back'});
    await h.close(t);
  });

  testWidgets(
    'RAW the About chip and the About line show the mock name in plain words',
    (t) async {
      final h = await chatOf(
        t,
        mockItem('f1', 5, name: 'Tag **back** `x`', version: 3),
      );
      await h.send(t, 'hello');
      expect(
        find.text('About Tag back x'),
        findsNWidgets(2),
        reason: 'chip and line',
      );
      expect(h.texts.single['about'], {
        'mock': 5,
        'name': 'Tag **back** `x`',
        'version': 3,
      });
      await h.computer(
        t,
        (seq) => [
          ownMessage(
            seq,
            'm1',
            'hello',
            about: {'mock': 5, 'name': 'Tag **back** `x`', 'version': 3},
          ),
        ],
      );
      expect(
        find.textContaining('**', findRichText: true),
        findsNothing,
        reason: 'line',
      );
      expect(
        find.textContaining('`', findRichText: true),
        findsNothing,
        reason: 'line',
      );
      expect(
        find.textContaining('About Tag back x', findRichText: true),
        findsNWidgets(3), // chip, the sent line, the computer's line
      );
      await h.close(t);
    },
  );

  // Test E
  testWidgets('a name with quotes goes unchanged', (t) async {
    final h = await chatOf(
      t,
      mockItem('f1', 5, name: 'Tag "back"', version: 3),
    );
    await h.send(t, 'hello');
    expect((h.texts.single['about']! as Map)['name'], 'Tag "back"');
    await h.close(t);
  });

  // Test F
  testWidgets('a failed text sent again carries the mock once more', (t) async {
    final h = await chatOf(t, mockItem('f1', 5, version: 3));
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await h.send(t, 'hello');
    expect(h.box(t), 'hello', reason: 'setup: the text stayed');
    expect(aboutChip, findsOneWidget);
    h.repo.sendResult = null;
    await h.tap(t, 'admin-talk-send');
    expect(h.texts, hasLength(2));
    expect(h.texts.last['about'], about);
    await h.close(t);
  });

  // Test G
  testWidgets(
    'point 9: a chat opened from the Talk tab has no chip and sends none',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      expect(k('admin-talk-input'), findsOneWidget);
      expect(aboutChip, findsNothing);
      await h.send(t, 'hello');
      expect(h.texts.single['text'], 'hello');
      expect(h.texts.single.containsKey('about'), isFalse);
      await h.close(t);
    },
  );

  // Test H
  testWidgets('point 9: no chip in the Talk tab after a mock chat was open', (
    t,
  ) async {
    final h = await chatOf(t, mockItem('f1', 5, version: 3));
    expect(aboutChip, findsOneWidget);
    await t.tapAt(const Offset(10, 10));
    await h.go(t);
    await t.tap(find.text(l10nEn.adminPreviewClose));
    await h.go(t);
    await h.openTab(t, 'Talk');
    await h.tap(t, 'admin-conv-tile-c1');
    expect(k('admin-talk-input'), findsOneWidget);
    expect(aboutChip, findsNothing);
    await h.close(t);
  });

  // Test I
  testWidgets(
    'points 4 and 8: the bubble shows the mock, an old message shows nothing',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      await h.computer(
        t,
        (seq) => [
          ownMessage(seq, 'm1', 'with a mock', about: about),
          ownMessage(seq, 'm2', 'an old one'),
        ],
      );
      expect(find.text('About Tag back'), findsOneWidget);
      expect(find.textContaining('About '), findsOneWidget);
      expect(
        t.getTopLeft(find.text('About Tag back')).dy,
        lessThan(t.getTopLeft(find.textContaining('with a mock')).dy),
      );
      expect(find.textContaining('an old one'), findsOneWidget);
      await h.close(t);
    },
  );

  // Test J
  testWidgets(
    'a damaged mock on a message: the message shows, without the line',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      await h.computer(
        t,
        (seq) => [
          ownMessage(
            seq,
            'm1',
            'still here',
            about: {'mock': 'x', 'name': 'Tag back'},
          ),
        ],
      );
      expect(find.textContaining('still here'), findsOneWidget);
      expect(find.textContaining('About '), findsNothing);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  // Test K
  testWidgets('point 7: Approve sends its own words and nothing about a mock', (
    t,
  ) async {
    final h = MockListHost();
    await h.openPanels(t);
    await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
    await h.openTab(t, 'Mock');
    await h.openMock(t, 'f1');
    await h.tap(t, 'admin-preview-approve');
    expect(h.texts.single['text'], 'Approved: Mock-M-00005 version 3');
    expect(h.texts.single.containsKey('about'), isFalse);
    await h.close(t);
  });

  // Test L
  testWidgets('a name of 60 characters goes whole', (t) async {
    final name = 'n' * 60;
    final h = await chatOf(t, mockItem('f1', 5, name: name, version: 3));
    await h.send(t, 'hello');
    expect((h.texts.single['about']! as Map)['name'], name);
    await h.close(t);
  });

  // Test M
  for (final (what, name) in [
    ('of 61 characters', 'n' * 61),
    ('with a line break', 'Tag\nback'),
  ]) {
    testWidgets('a name $what is never a mock, so it is never sent as one', (
      t,
    ) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.addMocks(t, [
        mockItem('f1', 5, name: name, version: 3),
        mockItem('f2', 7, version: 1),
      ]);
      await h.openTab(t, 'Mock');
      expect(mockRow('f2'), findsOneWidget, reason: 'setup: a good one shows');
      expect(mockRow('f1'), findsNothing);
      expect(t.takeException(), isNull);
      await h.close(t);
    });
  }
}
