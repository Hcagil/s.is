import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_chat_message.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

import 'admin_file_fakes.dart';

/// Helper to create an [AdminFileEntry] with optional overrides.
AdminFileEntry entry({
  AdminFileDir dir = AdminFileDir.down,
  String name = 'a.txt',
  String? localPath,
  AdminFilePointer? pointer,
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
  );
}

void main() {
  group('adminChatMessage', () {
    test('M1 ids carried over', () {
      final e = entry();
      final m = adminChatMessage(e);
      expect(m.id, equals('f1'));
      expect(m.conversationId, equals('c1'));
    });

    test('M2 up entry -> senderId == owner', () {
      final e = entry(dir: AdminFileDir.up);
      final m = adminChatMessage(e);
      expect(m.senderId, equals('owner'));
    });

    test('M3 down entry -> senderId == manager', () {
      final e = entry(dir: AdminFileDir.down);
      final m = adminChatMessage(e);
      expect(m.senderId, equals('manager'));
    });

    test('M4 down entry, localPath null -> attachmentPath isNotNull', () {
      final e = entry(dir: AdminFileDir.down, localPath: null);
      final m = adminChatMessage(e);
      expect(m.attachmentPath, isNotNull);
    });

    test('M5 down entry, localPath /tmp/in/a.bin -> attachmentPath isNull', () {
      final e = entry(dir: AdminFileDir.down, localPath: '/tmp/in/a.bin');
      final m = adminChatMessage(e);
      expect(m.attachmentPath, isNull);
    });

    test('M6 up entry, localPath null -> attachmentPath isNull', () {
      final e = entry(dir: AdminFileDir.up, localPath: null);
      final m = adminChatMessage(e);
      expect(m.attachmentPath, isNull);
    });

    test('M7 pointer mime wins over extension', () {
      final p = testPointer(name: 'clip.mp4', mime: 'application/pdf');
      final e = entry(dir: AdminFileDir.down, name: 'clip.mp4', pointer: p);
      final m = adminChatMessage(e);
      expect(m.file!.mime, equals('application/pdf'));
    });

    test('M8 no pointer, name clip.mp4 -> mime video/mp4 and durationMs 0', () {
      final e = entry(dir: AdminFileDir.down, name: 'clip.mp4');
      final m = adminChatMessage(e);
      expect(m.file!.mime, equals('video/mp4'));
      expect(m.file!.durationMs, equals(0));
    });

    test('M9 no pointer, non-video name a.pdf -> durationMs null', () {
      final e = entry(dir: AdminFileDir.down, name: 'a.pdf');
      final m = adminChatMessage(e);
      expect(m.file!.durationMs, isNull);
    });

    test('M10 pointer with mime video/mp4 and name v.bin -> durationMs 0', () {
      final p = testPointer(name: 'v.bin', mime: 'video/mp4');
      final e = entry(dir: AdminFileDir.down, name: 'v.bin', pointer: p);
      final m = adminChatMessage(e);
      expect(m.file!.durationMs, equals(0));
    });
  });
}
