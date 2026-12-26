// test/features/admin_panels/application/admin_own_folder_wiring_test.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_copies.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/main.dart' show adminCopiesOverrides;

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/video_fakes.dart' show DeviceVideosFake;
import '../../../support/video_gallery_fakes.dart' show VideoGalleryFake;
import '../presentation/admin_talk_picture_card_test.dart' show sendPhoto;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // main() itself cannot run in a test: this only guards that it uses the list.
  test('main() puts adminCopiesOverrides() into the scope of the app', () {
    final code = File('lib/main.dart')
        .readAsLinesSync()
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(code, contains('...adminCopiesOverrides()'));
  });

  test('the real start: a copy of Admin Panels lies in files/admin and the clearing leaves the chat alone', () async {
    final p = OwnFolderPhone();
    final c = ProviderContainer.test(overrides: adminCopiesOverrides());
    final path = await c.read(adminDeviceFilesProvider).pathFor('m1', 'a.pdf');
    expect(path, '${p.admin.path}/m1/a.pdf');
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('a');
    await c.read(adminCopiesClearProvider)();
    expect(p.admin.existsSync(), isFalse);
    expect(p.chatFile.existsSync(), isTrue);
  });

  test('the real start: videos and the video grid of Admin Panels have their own services', () async {
    // Without its own line a service falls back to the one of the chat.
    final own = ProviderContainer.test(
      overrides: [
        deviceVideosProvider.overrideWithValue(DeviceVideosFake()),
        videoGalleryProvider.overrideWithValue(VideoGalleryFake()),
        ...adminCopiesOverrides(),
      ],
    );
    expect(
      own.read(adminDeviceVideosProvider).runtimeType.toString(),
      'FlutterDeviceVideos',
    );
    expect(
      own.read(adminVideoGalleryProvider).runtimeType.toString(),
      'PhotoManagerVideoGallery',
    );
  });

  testWidgets(
    'the real start: a sent photo lies in files/admin and the owner wipe empties it',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final h = TalkPickerHost(root: p.files, extra: adminCopiesOverrides());
      await h.open(t);
      await sendPhoto(t, h);
      await h.go(t);
      expect(h.fileMessages, hasLength(1), reason: 'setup');
      expect(p.copies, isNotEmpty, reason: 'setup');
      expect(p.copies.where((c) => !c.startsWith('admin/')), isEmpty);
      h.repo.statusResult = const Ok<AdminStatus?>(null);
      unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
      await h.go(t, 40);
      expect(h.unlocked, isFalse, reason: 'setup: wiped');
      expect(p.copies, isEmpty);
      expect(p.chatFile.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );
}
