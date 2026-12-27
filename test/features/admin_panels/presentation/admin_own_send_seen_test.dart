import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/attach_flow.dart' show tick;
import '../../../support/disk_videos_fake.dart';
import '../../../support/fakes.dart' show photoPng, pngBytes;
import '../../../support/mock_list_host.dart';
import '../../../support/question_links_rig.dart' show docFile;
import '../application/admin_file_fakes.dart' show testNowSeconds;

const ask = 'Q-M-00001';

void choose(MockListHost h, List<String> names) {
  h.files.pickResult = FilePick(
    files: [
      for (final (i, name) in names.indexed)
        PickedFile(
          id: 'n$i',
          path: (File('${h.root.path}/$name')..writeAsStringSync('%PDF')).path,
          name: name,
          mime: 'application/pdf',
          size: 4,
        ),
    ],
  );
}

/// A text message of the conversation.
AdminItem line(
  String id,
  int time,
  int seq, {
  String from = 'manager',
  String? text,
  Object? aid,
}) => AdminItem(
  id: 'm:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'at': time,
    'from': from,
    'text': text ?? 'line $id',
    'conv': 'c1',
    // the phone's own id, sent back with the owner's row
    'aid': ?aid,
  },
);

Future<MockListHost> start(WidgetTester t) async {
  final root = Directory.systemTemp.createTempSync('own_send');
  final v = DiskVideosFake(root.path);
  v.pickResult = VideoPick(videos: [v.source('a')]);
  final h = MockListHost(root: root, videos: v);
  h.gallery.loadResults['p0'] = PickedImage(
    bytes: Uint8List.fromList([...photoPng, 0]),
    contentType: 'image/jpeg',
    extension: 'jpg',
    preview: pngBytes,
  );
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
  await h.computer(
    t,
    (seq) => [
      for (var i = 1; i <= 40; i++)
        line(
          'm$i',
          testNowSeconds - 1000 + i,
          seq,
          text: i == 5 ? 'Please decide $ask' : null,
        ),
      AdminItem(
        id: 'q:$ask',
        kind: 'question',
        seq: seq,
        removed: false,
        fields: {
          'id': ask,
          'question': 'text $ask',
          'answers': ['a', 'b'],
          'conv': 'c1',
        },
      ),
    ],
  );
  return h;
}

final Map<String, Future<void> Function(WidgetTester, MockListHost)> places = {
  'from the Talk list': (t, h) async {
    await h.openTab(t, 'Talk');
    await h.tap(t, 'admin-conv-tile-c1');
    await h.go(t);
  },
  'in the half sheet over a mock': (t, h) async {
    await h.openTab(t, 'Mock');
    await h.openMockChat(t, 'f1');
  },
  'from a question': (t, h) async {
    await h.openTab(t, 'Questions');
    await t.tap(find.text('text $ask'));
    await h.go(t);
    await h.tap(t, 'admin-question-conv-$ask');
    await h.go(t);
  },
};

Future<void> scrollUp(WidgetTester t, MockListHost h) async {
  for (var i = 0; i < 8; i++) {
    final top = t.getTopLeft(k('admin-composer-c1')).dy;
    await t.dragFrom(Offset(200, top - 100), const Offset(0, 90));
    await h.go(t, 6);
  }
  expect(inView(t, 'admin-msg-m40'), isFalse, reason: 'setup: scrolled up');
}

final Map<String, Future<String> Function(WidgetTester, MockListHost)> sends = {
  'text': (t, h) async {
    await h.send(t, 'my own words');
    await h.computer(
      t,
      (seq) => [
        line(
          'own1',
          testNowSeconds + 1,
          seq,
          from: 'owner',
          text: 'my own words',
          aid: h.texts.last['answer_id'],
        ),
      ],
    );
    // The line from the tap on stays the same line: it keeps the phone's id.
    return 'admin-msg-${h.texts.last['answer_id']}';
  },
  'a photo': (t, h) async {
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0']);
    await h.tap(t, 'sheet-send');
    return 'admin-file-bubble-u${h.fileMessages.last['fileId']}';
  },
  'a video': (t, h) async {
    await h.clip(t, 'attach-video');
    await h.tap(t, 'video-send');
    h.videos.compressOk(0);
    await h.go(t);
    return 'admin-file-bubble-u${h.fileMessages.last['fileId']}';
  },
  'a file': (t, h) async {
    choose(h, ['Plan.pdf']);
    await h.clip(t, 'attach-file');
    return 'admin-file-bubble-u${h.fileMessages.last['fileId']}';
  },
};

bool inView(WidgetTester t, String key) {
  if (k(key).evaluate().isEmpty) return false;
  final rect = t.getRect(k(key));
  return rect.top < boxTop(t) - 1 && rect.bottom > 0;
}

double boxTop(WidgetTester t) => t.getTopLeft(k('admin-composer-c1')).dy;

void main() {
  for (final placeName in places.keys) {
    for (final sendName in sends.keys) {
      testWidgets(
        '$placeName, scrolled up: $sendName I send is seen right above the box',
        (t) async {
          final h = await start(t);
          await places[placeName]!(t, h);
          await scrollUp(t, h);
          final key = await sends[sendName]!(t, h);
          await h.go(t, 20);
          expect(k(key), findsOneWidget);
          final row = t.getRect(k(key));
          expect(
            row.bottom,
            inInclusiveRange(boxTop(t) - 60, boxTop(t) + 0.5),
            reason: 'at the end, above the box',
          );

          final rows = find.byWidgetPredicate((w) {
            final key = w.key;
            return key is ValueKey<String> &&
                (key.value.startsWith('admin-msg-') ||
                    key.value.startsWith('admin-file-bubble-'));
          });
          for (final e in rows.evaluate()) {
            final other = t.getRect(
              find.byElementPredicate((x) => identical(x, e)),
            );
            expect(
              other.bottom,
              lessThanOrEqualTo(row.bottom + 0.5),
              reason: 'nothing below it',
            );
          }
          await h.close(t);
        },
      );
    }
  }

  for (final placeName in places.keys) {
    testWidgets(
      '$placeName, scrolled up: a message and a file that arrive do not move the list to its end',
      (t) async {
        final h = await start(t);
        await places[placeName]!(t, h);
        await scrollUp(t, h);
        await h.computer(
          t,
          (seq) => [line('n1', testNowSeconds + 1, seq, from: 'manager')],
        );
        await h.addMocks(t, [docFile('n2', 'ab' * 16)]);
        expect(inView(t, 'admin-msg-m40'), isFalse, reason: 'm40 not visible');
        expect(inView(t, 'admin-msg-n1'), isFalse, reason: 'n1 not visible');
        expect(
          inView(t, 'admin-file-bubble-n2'),
          isFalse,
          reason: 'n2 not visible',
        );
        await h.close(t);
      },
    );
  }
}
