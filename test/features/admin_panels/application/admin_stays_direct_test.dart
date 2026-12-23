import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_scene.dart';
import '../../../support/admin_door_rig.dart';
import '../../../support/admin_road_http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const fetch = 'admin_view_fetch';
  const send = 'admin_view_send';
  const state = 'admin_view_state';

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

  group('a photo upload fills the line', () {
    for (final late in [4, 8]) {
      test(
        'one check that takes $late s: the photo message and the next text go direct',
        () async {
          await fast(() async {
            final s = await DoorScene.onDirect(
              probeLimit: const Duration(seconds: 3),
            );
            s.transfer.hold = Completer<void>();
            final photo = s.sendFile('shot.png');
            await s.sec(10);
            expect(s.transfer.roads, [
              AdminRail.direct,
            ], reason: 'setup: a direct upload');
            s.rig.doorHttp.next[state] = [lateCall(Duration(seconds: late))];
            await s.worstMoment(8);
            expect(
              s.rig.doorHttp.next[state],
              isEmpty,
              reason: 'setup: the late check happened',
            );
            await bothDirect(s, () {
              s.transfer.hold!.complete();
              return photo;
            });
          });
        },
      );
    }

    test('guard: one check that takes 2 s: the photo message and the next text go direct', () async {
      await fast(() async {
        final s = await DoorScene.onDirect(
          probeLimit: const Duration(seconds: 3),
        );
        s.transfer.hold = Completer<void>();
        final photo = s.sendFile('shot.png');
        await s.sec(10);
        expect(s.transfer.roads, [
          AdminRail.direct,
        ], reason: 'setup: a direct upload');
        s.rig.doorHttp.next[state] = [lateCall(Duration(seconds: 2))];
        await s.worstMoment(8);
        expect(
          s.rig.doorHttp.next[state],
          isEmpty,
          reason: 'setup: the late check happened',
        );
        await bothDirect(s, () {
          s.transfer.hold!.complete();
          return photo;
        });
      });
    });
  });

  group('back from the background after 45 s', () {
    const cases = <String, (String, ScriptedCall)>{
      'a fetch whose connection is closed': (fetch, brokenCall),
      'a fetch answered with an error': (fetch, errorCall),
      'a check without an answer': (state, lostCall),
      'a check whose connection is closed': (state, brokenCall),
    };

    for (final MapEntry(key: name, value: (asked, fault)) in cases.entries) {
      test('$name: a photo sent at once goes direct', () async {
        await fast(() async {
          final s = await DoorScene.onDirect(
            probeLimit: const Duration(seconds: 3),
          );
          s.ctrl.setForeground(false);
          await s.sec(45);
          s.rig.doorHttp.next[asked] = [fault];
          s.ctrl.setForeground(true);
          await s.worstMoment(12);
          expect(
            s.rig.doorHttp.next[asked],
            isEmpty,
            reason: 'setup: the one lost call happened',
          );
          await bothDirect(s, () => s.sendFile('shot.png'));
          expect(s.transfer.roads, [
            AdminRail.direct,
          ], reason: 'the picture itself went direct');
        });
      });
    }

    test('guard: no lost call: a photo sent at once goes direct', () async {
      await fast(() async {
        final s = await DoorScene.onDirect(
          probeLimit: const Duration(seconds: 3),
        );
        s.ctrl.setForeground(false);
        await s.sec(45);
        s.ctrl.setForeground(true);
        await bothDirect(s, () => s.sendFile('shot.png'));
        expect(s.transfer.roads, [
          AdminRail.direct,
        ], reason: 'the picture itself went direct');
      });
    });
  });
}
