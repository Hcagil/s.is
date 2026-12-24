import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  /// The conversation c1 is open and names the mock; [zip] is where its file is.
  Future<void> show(
    WidgetTester t,
    AdminItem mock, {
    String zip = '/tmp/in/a.zip',
    List<Map<String, int>>? approved,
    List<AdminItem> more = const [],
  }) async {
    r.transfer.receiveResult = Ok(zip);
    r.load(
      [convOf('c1'), says('c1', 'm1', 'Mock-M-00005 is ready'), ...more],
      files: [mock],
      approved: approved,
    );
    await r.open(t, size: const Size(411, 1200));
    await r.talk(t, 'c1');
  }

  Future<void> tapMock(WidgetTester t) =>
      r.tapLink(t, 'Mock-M-00005', within: 'admin-msg-m1');

  linksScene(
    r,
    'point 6: tapping a mock number opens that mock, not another one',
    (t) async {
      await show(
        t,
        mockFile('f1', 5, '1' * 32, version: 1),
        zip: '/tmp/in/five.zip',
      );
      r.q.now = r.q.now.add(const Duration(minutes: 1));
      await r.change(
        t,
        files: [mockFile('f2', 6, '2' * 32, version: 1, name: 'Other')],
        localPath: '/tmp/in/six.zip',
      );
      await tapMock(t);
      expect(find.text('mock view'), findsOneWidget);
      expect(r.opened, ['/tmp/in/five.zip']);
    },
  );

  linksScene(r, 'point 6: a mock that is not approved shows Approve', (
    t,
  ) async {
    await show(t, mockFile('f1', 5, '1' * 32, version: 2));
    await tapMock(t);
    expect(byK('admin-preview-approve'), findsOneWidget);
    expect(byK('admin-preview-approved'), findsNothing);
  });

  linksScene(r, 'point 6: an approved mock opens too and shows Approved', (
    t,
  ) async {
    await show(
      t,
      mockFile('f1', 5, '1' * 32, version: 2),
      approved: [
        {'n': 5, 'v': 2},
      ],
    );
    await tapMock(t);
    expect(find.text('mock view'), findsOneWidget);
    expect(byK('admin-preview-approved'), findsOneWidget);
    expect(byK('admin-preview-approve'), findsNothing);
  });

  linksScene(
    r,
    'point 6: a mock with an older approved version shows Approve',
    (t) async {
      await show(
        t,
        mockFile('f1', 5, '1' * 32, version: 2),
        approved: [
          {'n': 5, 'v': 1},
        ],
      );
      await tapMock(t);
      expect(byK('admin-preview-approve'), findsOneWidget);
    },
  );

  linksScene(r, 'point 6: a mock with several versions opens the newest', (
    t,
  ) async {
    await show(
      t,
      mockFile('f1', 5, '1' * 32, version: 1),
      zip: '/tmp/in/old.zip',
    );
    r.q.now = r.q.now.add(const Duration(minutes: 1));
    await r.change(
      t,
      files: [mockFile('f2', 5, '2' * 32, version: 2)],
      localPath: '/tmp/in/new.zip',
    );
    await tapMock(t);
    expect(r.opened, ['/tmp/in/new.zip']);
  });

  linksScene(
    r,
    'point 7: Back from the mock returns to the same conversation',
    (t) async {
      await show(t, mockFile('f1', 5, '1' * 32, version: 1));
      await r.type(t, 'half typed');
      await tapMock(t);
      await r.back(t);
      expect(find.text('mock view'), findsNothing);
      expect(byK('admin-msg-m1'), findsOneWidget);
      expect(r.box(t), 'half typed');
      for (var i = 0; i < 2; i++) {
        await tapMock(t);
        expect(find.text('mock view'), findsOneWidget);
        await r.back(t);
        expect(find.text('mock view'), findsNothing);
        expect(byK('admin-msg-m1'), findsOneWidget);
        expect(r.box(t), 'half typed');
      }
    },
  );

  linksScene(
    r,
    'points 4, 7, 10: a question opened from the half sheet of a mock leads back to that sheet, three times',
    (t) async {
      await show(
        t,
        mockFile('f1', 5, '1' * 32, version: 1),
        more: [
          says('c1', 'm2', 'newest: Q-M-00001', at: 2000, seq: 5),
          r.q.q('Q-M-00001', conv: 'c1'),
        ],
      );
      await tapMock(t);
      await r.tapKey(t, 'admin-preview-chat');
      expect(byK('admin-talk-input'), findsOneWidget);
      await r.type(t, 'typed in the sheet');
      await t.ensureVisible(byK('admin-msg-m2'));
      await r.go(t);
      for (var i = 0; i < 3; i++) {
        await r.tapLink(t, 'Q-M-00001', within: 'admin-msg-m2');
        expect(byK('admin-questions-back'), findsOneWidget);
        expect(find.text('text Q-M-00001'), findsOneWidget);
        await r.back(t);
        expect(byK('admin-questions-back'), findsNothing);
        expect(byK('admin-msg-m2'), findsOneWidget);
        expect(r.box(t), 'typed in the sheet');
        expect(find.text('mock view'), findsOneWidget);
      }
    },
  );
}
