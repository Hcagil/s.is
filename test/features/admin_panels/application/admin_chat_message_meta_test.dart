import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_chat_message.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_models.dart';

import 'admin_file_fakes.dart';

/// Helper to create an [AdminFileEntry] with optional overrides.
AdminFileEntry entry({
  AdminFileDir dir = AdminFileDir.down,
  String name = 'a.bin',
  String? localPath,
  AdminFilePointer? pointer,
  AdminFileMeta? meta,
}) {
  return AdminFileEntry(
    id: 'f1',
    dir: dir,
    name: name,
    size: 100,
    state: AdminFileState.ready,
    at: testNowSeconds,
    conv: 'c1',
    localPath: localPath,
    pointer: pointer,
    meta: meta,
  );
}

AdminMessage talk(String text, {String? caption}) => AdminMessage(
  id: 'm1',
  at: testNowSeconds,
  from: 'manager',
  text: text,
  conv: 'c1',
  caption: caption,
);

void main() {
  group('adminChatMessage - meta handling', () {
    test('K1b media image beats pointer mime when the pointer carries the meta too', () {
      final json = {
        ...testPointer(name: 'p.png', mime: 'image/png').toJson(),
        'media': 'image',
      };
      final p = AdminFilePointer.tryParse(json, AdminFileDir.down)!;
      expect(p.meta.media, 'image');
      final e = entry(name: 'p.png', meta: p.meta, pointer: p);
      final m = adminChatMessage(e);
      expect(m.file!.mime, equals('image/jpeg'));
    });

    test('K2 media video with duration', () {
      final e = entry(
        name: 'a.bin',
        meta: AdminFileMeta(media: 'video', durationMs: 41000),
      );
      final m = adminChatMessage(e);
      expect(m.file!.mime.startsWith('video/'), isTrue);
      expect(m.file!.durationMs, equals(41000));
    });

    test('K3 media video without duration', () {
      final e = entry(
        name: 'a.bin',
        meta: AdminFileMeta(media: 'video'),
      );
      final m = adminChatMessage(e);
      expect(m.file!.durationMs, equals(0));
    });

    test('K4 body from meta caption beats argument', () {
      final e = entry(meta: AdminFileMeta(caption: 'Hi'));
      final m = adminChatMessage(e, caption: talk('Talk'));
      expect(m.body, equals('Hi'));
    });

    test("K5 body from the line's caption, not its text", () {
      final e = entry();
      final m = adminChatMessage(e, caption: talk('Talk', caption: 'Cap'));
      expect(m.body, equals('Cap'));
    });

    test('K5b a line without a caption gives an empty body', () {
      final e = entry();
      final m = adminChatMessage(e, caption: talk('Talk'));
      expect(m.body, equals(''));
    });

    test('K6 body empty', () {
      final e = entry();
      final m = adminChatMessage(e);
      expect(m.body, equals(''));
    });

    test('K7 empty meta changes nothing', () {
      final e1 = entry(name: 'clip.mp4');
      final m1 = adminChatMessage(e1);
      final e2 = entry(name: 'clip.mp4', meta: AdminFileMeta());
      final m2 = adminChatMessage(e2);
      expect(m1.file!.mime, equals(m2.file!.mime));
      expect(m1.file!.durationMs, equals(m2.file!.durationMs));
      expect(m1.body, equals(m2.body));
      expect(m1.attachmentPath, equals(m2.attachmentPath));
      expect(m1.senderId, equals(m2.senderId));
    });
  });
}
