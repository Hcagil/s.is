import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/secure_admin_file_store.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';

import '../../../support/admin_own_photo_rig.dart';

/// Tests that wiping the admin files while a sent photo is being copied
/// leaves no trace of the photo and that without a wipe both photos
/// remain.
void main() {
  // Closes the app so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(OwnPhotoRig rig) body) {
    testWidgets(name, (tester) async {
      final rig = OwnPhotoRig(tester);
      await body(rig);
      await rig.stop();
    });
  }

  /// The intake waits in the copy of the sent photo; a second line brings a photo to download.
  Future<Completer<void>> intakeWaits(OwnPhotoRig rig, AdminRail road) async {
    rig.start(road);
    rig.full(road, []);
    await rig.openConversation();
    rig.server(road).sendFailure = const NetworkFailure('x');
    await rig.sendPhoto();
    rig.server(road).sendFailure = null;
    expect(rig.transfer.kept, isEmpty, reason: 'setup: not kept yet');
    final hold = Completer<void>();
    rig.transfer.keepSentHold = hold;
    rig.delta(road, [
      ownLine('m-1', fileId: rig.sentId(road, 0)),
      ownLine('m-2', from: 'manager', file: photoPointer(), seq: 3),
    ]);
    rig.now = rig.now.add(const Duration(seconds: 5));
    unawaited(rig.container.read(adminPanelsProvider.notifier).refresh());
    await rig.frames();
    expect(rig.transfer.kept, ['/p/name.jpg'], reason: 'setup: the copy runs');
    expect(
      rig.transfer.receives,
      isEmpty,
      reason: 'setup: nothing downloaded yet',
    );
    return hold;
  }

  Future<List<AdminFileEntry>> stored(OwnPhotoRig rig) async {
    final f = SecureAdminFileStore().load();
    await rig.frames();
    return f;
  }

  for (final road in [AdminRail.cloud, AdminRail.direct]) {
    final r = road.name;
    scene('$r: a wipe while a sent photo is copied leaves nothing behind', (
      rig,
    ) async {
      final hold = await intakeWaits(rig, road);
      final wiped = rig.container.read(adminFilesProvider.notifier).wipe();
      await rig.frames();
      hold.complete();
      rig.transfer.keepSentHold = null;
      await rig.frames();
      await wiped;
      await rig.frames();
      expect(
        rig.container.read(adminFilesProvider),
        isEmpty,
        reason: 'no entry',
      );
      expect(
        await stored(rig),
        isEmpty,
        reason: 'no pointer kept on the phone',
      );
      expect(
        rig.transfer.receives,
        isEmpty,
        reason: 'nothing downloaded afterwards',
      );
      expect(
        rig.transfer.deletedFiles,
        contains('/tmp/admin_files/sent/name.jpg'),
        reason: 'the new copy is deleted',
      );
    });

    scene('$r: control, without a wipe both photos are there', (rig) async {
      final hold = await intakeWaits(rig, road);
      hold.complete();
      rig.transfer.keepSentHold = null;
      await rig.frames();
      expect(
        rig.container.read(adminFilesProvider),
        hasLength(2),
        reason: 'two entries',
      );
      expect(rig.transfer.receives, hasLength(1), reason: 'one download');
      expect(
        await stored(rig),
        isNotEmpty,
        reason: 'pointer kept on the phone',
      );
    });
  }
}
