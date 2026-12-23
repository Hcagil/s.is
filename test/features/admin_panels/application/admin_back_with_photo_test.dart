import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart';
import '../../../support/admin_road_http.dart';

const fetch = 'admin_view_fetch';
const send = 'admin_view_send';

/// 45 s in the background, back, three calls run; they fail [lastAfter] apart at most.
///
/// If [oneDrop] is `true`, all three calls start together and fail as a single
/// drop. If `false`, the third call starts only after the first two have failed,
/// so it is treated as a separate drop.
Future<DoorScene> back({required bool oneDrop}) async {
  final s = await DoorScene.onDirect(probeLimit: const Duration(seconds: 3));
  s.ctrl.setForeground(false);
  await s.sec(45);
  const dies = (after: Duration(seconds: 2), what: OneCall.broken);
  s.rig.doorHttp.next[fetch] = [dies, dies];
  s.rig.doorHttp.next[send] = [dies];
  s.ctrl.setForeground(true);
  final calls = [
    s.rig.repo.fetch(0),
    s.rig.repo.fetch(0),
    if (oneDrop) s.rig.repo.send({'kind': 'seen'}),
  ];
  await Future<void>.delayed(const Duration(seconds: 1));
  if (oneDrop) {
    expect(
      s.rig.doorHttp.next[fetch],
      isEmpty,
      reason: 'setup: both fetches run',
    );
    expect(
      s.rig.doorHttp.next[send],
      isEmpty,
      reason: 'setup: the send runs too',
    );
  }
  for (final c in calls) {
    expect(await c, isA<Err<Object?>>(), reason: 'setup: it failed');
  }
  if (!oneDrop) {
    expect(
      await s.rig.repo.send({'kind': 'seen'}),
      isA<Err<Object?>>(),
      reason: 'setup: a new call fails too',
    );
  }
  return s;
}

Future<void> bothDirect(DoorScene s, Future<Object?> Function() photo) async {
  final door = s.rig.doorHttp.count(send);
  final cloud = s.rig.cloudHttp.count(send);
  final before = LinkRustApi.current.sealed.length;
  expect(await photo(), isNull, reason: 'the photo was sent');
  await s.ctrl.sendTalk('after the photo', conv: 'c:1');
  await s.sec(8);
  final mine = LinkRustApi.current.sealed
      .skip(before)
      .where((m) => m['kind'] != 'resync')
      .toList();
  expect(mine, hasLength(2), reason: 'setup: the photo message and the text');
  expect(mine.first['fileId'], isNotNull, reason: 'the photo comes first');
  expect(mine.last['text'], 'after the photo');
  expect(
    s.rig.cloudHttp.count(send),
    cloud,
    reason: 'nothing went by the cloud',
  );
  expect(
    s.rig.doorHttp.count(send),
    greaterThanOrEqualTo(door + 2),
    reason: 'both went direct',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  group('back from the background after 45 s', () {
    test('three calls fail at once on return, then a photo: everything goes direct', () async {
      await fast(() async {
        final s = await back(oneDrop: true);
        expect(
          s.rig.tunnel.rail,
          AdminRail.direct,
          reason: 'one drop is one failure',
        );
        await bothDirect(s, () => s.sendFile('shot.png'));
        expect(s.transfer.roads, [
          AdminRail.direct,
        ], reason: 'the picture itself went direct');
      });
    });

    test(
      'guard: the third call starts after the first two failed: the cloud',
      () async {
        await fast(() async {
          final s = await back(oneDrop: false);
          expect(s.rig.tunnel.rail, AdminRail.cloud);
        });
      },
    );
  });
}
