import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/attach_flow.dart' show tick;
import '../../../support/disk_videos_fake.dart';
import '../../../support/fakes.dart' show photoPng, pngBytes;
import '../../../support/mock_list_host.dart';

const about = {'mock': 5, 'name': 'Tag back', 'version': 3};
// the bubble's number (the chip's also carries the version)
final aboutLine = find.text('\u00a0\u00b7\u00a0Mock\u2011M\u201100005');
final aboutName = find.text('About Tag back');

/// The chat opened inside mock 5 "Tag back" v3.
Future<void> openChat(WidgetTester t, MockListHost h) async {
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
  await h.openTab(t, 'Mock');
  await h.openMockChat(t, 'f1');
}

/// The chooser of the phone answers these files, really on disk.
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

/// What every sent file says about a mock.
List<Object?> abouts(MockListHost h) => [
  for (final m in h.fileMessages) m['about'],
];

Future<void> tapX(WidgetTester t, MockListHost h) async {
  await t.tap(find.byTooltip('Send without Tag back'));
  await h.go(t);
}

/// Helper to create a picked image with a unique byte.
PickedImage photo(int i) => PickedImage(
  bytes: Uint8List.fromList([...photoPng, i]),
  contentType: 'image/jpeg',
  extension: 'jpg',
  preview: pngBytes,
);

void main() {
  // Test A
  testWidgets('points 3 and 4: a file carries the mock, its bubble shows it', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    choose(h, ['Plan.pdf']);
    expect(aboutLine, findsNothing, reason: 'setup: nothing sent yet');
    await h.clip(t, 'attach-file');
    expect(abouts(h), [about]);
    expect(aboutLine, findsOneWidget);
    expect(aboutName, findsWidgets);
    expect(aboutChip, findsOneWidget, reason: 'the chip stays');
    await h.close(t);
  });

  // Test B
  testWidgets('point 3: one photo carries the mock', (t) async {
    final h = MockListHost();
    await openChat(t, h);
    h.gallery.loadResults['p0'] = photo(0);
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0']);
    await h.tap(t, 'sheet-send');
    expect(abouts(h), [about]);
    expect(aboutLine, findsOneWidget);
    await h.close(t);
  });

  // Test C
  testWidgets('point 3: three photos of one pick all carry the same mock', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    h.gallery.loadResults['p0'] = photo(0);
    h.gallery.loadResults['p1'] = photo(1);
    h.gallery.loadResults['p2'] = photo(2);
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0', 'p1', 'p2']);
    await h.tap(t, 'sheet-send');
    await h.go(t, 40);
    expect(abouts(h), [about, about, about]);
    await h.close(t);
  });

  // Test D
  testWidgets('point 3: a video carries the mock', (t) async {
    final root = Directory.systemTemp.createTempSync('mock_video');
    final v = DiskVideosFake(root.path);
    v.pickResult = VideoPick(videos: [v.source('a')]);
    final h = MockListHost(root: root, videos: v);
    await openChat(t, h);
    await h.clip(t, 'attach-video');
    await h.tap(t, 'video-send');
    v.compressOk(0);
    await h.go(t);
    expect(abouts(h), [about]);
    expect(aboutLine, findsOneWidget);
    await h.close(t);
  });

  // Test E
  testWidgets('point 2: after x a file carries nothing and shows no line', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    await tapX(t, h);
    expect(aboutChip, findsNothing);
    choose(h, ['Plan.pdf']);
    await h.clip(t, 'attach-file');
    expect(h.fileMessages, hasLength(1));
    expect(h.fileMessages.single.containsKey('about'), isFalse);
    expect(aboutLine, findsNothing);
    await h.close(t);
  });

  // Test F
  testWidgets('two files of one pick both carry it, a later one too', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    choose(h, ['Plan.pdf', 'List.pdf']);
    await h.clip(t, 'attach-file');
    expect(abouts(h), [about, about]);
    choose(h, ['Third.pdf']);
    await h.clip(t, 'attach-file');
    expect(abouts(h), [about, about, about]);
    await h.close(t);
  });
}
