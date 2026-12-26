import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/talk_picker_host.dart';
import '../application/admin_fakes.dart' show snapRow;
import 'admin_talk_picture_card_test.dart' show sendPhoto;

void main() {
  testWidgets(
    'the owner wipe runs while the chooser copies a file (the copy is already there)',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final h = TalkPickerHost(root: p.files, extra: p.extra);
      await h.open(t);
      p.chooser.copiedBeforeGate = true;
      p.chooser.gate = Completer<void>();
      await h.clip(t, 'attach-file');
      await h.go(t);
      expect(p.copies, isNotEmpty, reason: 'setup: the chooser is still open');
      h.repo.statusResult = const Ok<AdminStatus?>(null);
      unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
      await h.go(t, 40);
      expect(h.unlocked, isFalse, reason: 'setup: wiped');
      expect(p.copies, isEmpty, reason: 'the wipe cleared the own folder');
      p.chooser.gate!.complete();
      await h.go(t, 60);
      expect(
        p.copies,
        isEmpty,
        reason: 'nothing the chooser wrote late is left',
      );
      expect(h.transfer.asks, isEmpty);
      expect(h.fileMessages, isEmpty);
      expect(p.chatFile.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'the owner wipe runs while the chooser copies a file (the copy comes later)',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final h = TalkPickerHost(root: p.files, extra: p.extra);
      await h.open(t);
      p.chooser.copiedBeforeGate = false;
      p.chooser.gate = Completer<void>();
      await h.clip(t, 'attach-file');
      await h.go(t);
      expect(p.copies, isEmpty, reason: 'setup: the chooser is still open');
      h.repo.statusResult = const Ok<AdminStatus?>(null);
      unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
      await h.go(t, 40);
      expect(h.unlocked, isFalse, reason: 'setup: wiped');
      expect(p.copies, isEmpty, reason: 'the wipe cleared the own folder');
      p.chooser.gate!.complete();
      await h.go(t, 60);
      expect(
        p.copies,
        isEmpty,
        reason: 'nothing the chooser wrote late is left',
      );
      expect(h.transfer.asks, isEmpty);
      expect(h.fileMessages, isEmpty);
      expect(p.chatFile.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'the link changes: no private copy stays and the next send works',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final h = TalkPickerHost(root: p.files, extra: p.extra);
      await h.open(t);
      await sendPhoto(t, h);
      await h.go(t);
      expect(h.fileMessages, hasLength(1), reason: 'setup');
      final before = List<String>.from(p.copies);
      expect(before, isNotEmpty, reason: 'setup: a copy is kept');
      h.repo.statusResult = const Ok<AdminStatus?>(
        AdminStatus(AdminLinkPhase.linked, epoch: 2),
      );
      h.repo.fetchQueue = [
        [snapRow(20, 1, snapId: 's2', cursor: 5, items: h.items, epoch: 2)],
      ];
      unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
      await h.go(t, 60);
      expect([
        for (final c in p.copies)
          if (before.contains(c)) c,
      ], isEmpty);
      expect(p.copies, isEmpty);
      expect(h.entries, isEmpty);
      expect(h.unlocked, isTrue, reason: 'setup: linked again');
      final back = find.byKey(const ValueKey('admin-talk-back'));
      if (back.evaluate().isEmpty) {
        await t.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
        await h.go(t);
      }
      h.repo.sent.clear();
      final asks = h.transfer.asks.length;
      await sendPhoto(t, h);
      await h.go(t);
      expect(h.transfer.asks, hasLength(asks + 1));
      expect(
        h.transfer.asks.last.bytes,
        isNotNull,
        reason: 'the copy was there to upload',
      );
      expect(h.fileMessages, hasLength(1));
      expect(p.copies, isNotEmpty);
      expect(p.copies.where((c) => !c.startsWith('admin/')), isEmpty);
      expect(p.chatFile.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );
}
