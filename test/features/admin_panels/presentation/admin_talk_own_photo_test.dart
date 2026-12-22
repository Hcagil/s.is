import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_own_photo_rig.dart';

void main() {
  // Closes the app so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(OwnPhotoRig rig) body) {
    testWidgets(name, (tester) async {
      final rig = OwnPhotoRig(tester);
      await body(rig);
      await rig.stop();
    });
  }

  for (final road in [AdminRail.cloud, AdminRail.direct]) {
    final r = road.name;
    scene('$r: a photo sent now becomes one card in place of its line', (
      rig,
    ) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      await rig.sendPhoto();
      rig.delta(road, [ownLine('m-1', fileId: rig.sentId(road, 0))]);
      await rig.poll();
      rig.expectHolds('m-1');
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
    });

    scene('$r: the same photo sent twice, saved as name (1), gives two cards', (
      rig,
    ) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      await rig.sendPhoto();
      await rig.sendPhoto();
      expect(rig.sentId(road, 0), isNot(rig.sentId(road, 1)));
      rig.delta(road, [
        ownLine('m-1', fileId: rig.sentId(road, 0)),
        ownLine(
          'm-2',
          fileId: rig.sentId(road, 1),
          savedAs: 'name (1).jpg',
          seq: 3,
        ),
      ]);
      await rig.poll();
      rig.expectHolds('m-1');
      rig.expectHolds('m-2');
      expect(photoCards, findsNWidgets(2));
      expect(photoLine('m-1'), findsNothing);
      expect(photoLine('m-2'), findsNothing);
    });

    scene('$r: the folder named in the text does not matter', (rig) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      await rig.sendPhoto();
      rig.delta(road, [
        ownLine('m-1', fileId: rig.sentId(road, 0), folder: oldFolder),
      ]);
      await rig.poll();
      rig.expectHolds('m-1');
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
    });

    scene('$r: the card is still there after an app restart', (rig) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      await rig.sendPhoto();
      final line = ownLine('m-1', fileId: rig.sentId(road, 0));
      rig.delta(road, [line]);
      await rig.poll();
      rig.expectHolds('m-1');
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
      await rig.stop();
      rig.start(road);
      rig.full(road, [line]);
      await rig.openConversation();
      await rig.poll();
      rig.expectHolds('m-1');
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
    });

    scene('$r: the card is still there after a full state', (rig) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      await rig.sendPhoto();
      final line = ownLine('m-1', fileId: rig.sentId(road, 0));
      rig.delta(road, [line]);
      await rig.poll();
      rig.expectHolds('m-1');
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
      rig.full(road, [line]);
      await rig.poll();
      rig.expectHolds('m-1');
      expect(rig.transfer.wipes, 0);
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
    });

    scene(
      '$r: a photo that arrived although its answer was lost becomes a card',
      (rig) async {
        rig.start(road);
        rig.full(road, []);
        await rig.openConversation();
        rig.server(road).sendFailure = const NetworkFailure('x');
        await rig.sendPhoto();
        rig.server(road).sendFailure = null;
        final line = ownLine('m-1', fileId: rig.sentId(road, 0));
        rig.delta(road, [line]);
        await rig.poll();
        rig.expectHolds('m-1');
        expect(photoCards, findsOneWidget);
        expect(photoLine('m-1'), findsNothing);
      },
    );

    scene('$r: own photos that are not on this phone keep their lines', (
      rig,
    ) async {
      rig.start(road);
      rig.full(road, [
        ownLine('m-1', fileId: '1797508800000', folder: oldFolder),
        ownLine('m-2', folder: oldFolder, seq: 3),
      ]);
      await rig.openConversation();
      await rig.poll();
      rig.expectHolds('m-1');
      rig.expectHolds('m-2');
      expect(photoLine('m-1'), findsOneWidget);
      expect(photoLine('m-2'), findsOneWidget);
      expect(photoCards, findsNothing);
    });

    scene(
      '$r: an own photo that is not on this phone comes back when the computer sends its pointer',
      (rig) async {
        rig.transfer.receiveResult = const Ok('/tmp/in/name.jpg');
        rig.start(road);
        rig.full(road, [
          ownLine(
            'm-1',
            fileId: '1797508800000',
            folder: oldFolder,
            file: photoPointer(),
          ),
        ]);
        await rig.openConversation();
        await rig.poll();
        rig.expectHolds('m-1');
        expect(rig.transfer.receives, hasLength(1));
        expect(photoCards, findsOneWidget);
        expect(photoLine('m-1'), findsNothing);
      },
    );

    scene(
      '$r: an own photo without a file id comes back when the computer sends its pointer',
      (rig) async {
        rig.transfer.receiveResult = const Ok('/tmp/in/name.jpg');
        rig.start(road);
        rig.full(road, [
          ownLine('m-1', folder: oldFolder, file: photoPointer()),
        ]);
        await rig.openConversation();
        await rig.poll();
        rig.expectHolds('m-1');
        expect(rig.transfer.receives, hasLength(1));
        expect(photoCards, findsOneWidget);
        expect(photoLine('m-1'), findsNothing);
      },
    );

    scene(
      '$r: a pointer for a photo still on this phone gives one card and no download',
      (rig) async {
        rig.start(road);
        rig.full(road, []);
        await rig.openConversation();
        await rig.sendPhoto();
        final line = ownLine(
          'm-1',
          fileId: rig.sentId(road, 0),
          file: photoPointer(),
        );
        rig.delta(road, [line]);
        await rig.poll();
        rig.expectHolds('m-1');
        expect(rig.transfer.receives, isEmpty);
        expect(photoCards, findsOneWidget);
        expect(photoLine('m-1'), findsNothing);
      },
    );
  }

  for (final road in [AdminRail.cloud, AdminRail.direct]) {
    final r = road.name;
    scene('$r: control, a pointer on a line of the computer gives a card', (
      rig,
    ) async {
      rig.transfer.receiveResult = const Ok('/tmp/in/name.jpg');
      rig.start(road);
      rig.full(road, [
        ownLine('m-1', from: 'manager', source: 'say', file: photoPointer()),
      ]);
      await rig.openConversation();
      await rig.poll();
      rig.expectHolds('m-1');
      expect(rig.transfer.receives, hasLength(1));
      expect(photoCards, findsOneWidget);
    });

    scene(
      '$r: a listed own photo whose copy is gone is fetched again when the computer sends its pointer',
      (rig) async {
        rig.transfer.receiveResult = const Ok('/tmp/in/name.jpg');
        await rig.listSentWithoutCopy('1797508800000');
        rig.start(road);
        rig.full(road, [
          ownLine('m-1', fileId: '1797508800000', file: photoPointer()),
        ]);
        await rig.openConversation();
        await rig.poll();
        rig.expectHolds('m-1');
        expect(rig.transfer.receives, hasLength(1));
        expect(photoCards, findsOneWidget);
        expect(photoLine('m-1'), findsNothing);
      },
    );
  }

  scene('going from the direct road to the cloud keeps the card', (rig) async {
    final road = AdminRail.direct;
    rig.start(road);
    rig.full(road, []);
    await rig.openConversation();
    await rig.sendPhoto();
    final line = ownLine('m-1', fileId: rig.sentId(road, 0));
    rig.delta(road, [line]);
    await rig.poll();
    rig.full(AdminRail.cloud, [line]);
    rig.rail.next = AdminRail.cloud;
    await rig.poll();
    await rig.poll();
    rig.expectHolds('m-1');
    expect(rig.rail.rail, AdminRail.cloud);
    expect(rig.transfer.wipes, 0);
    expect(photoCards, findsOneWidget);
    expect(photoLine('m-1'), findsNothing);
  });
}
