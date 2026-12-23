import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_scene.dart';
import '../../../support/admin_door_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const fetch = 'admin_view_fetch';
  const send = 'admin_view_send';
  const state = 'admin_view_state';
  const errors = <String, (int, String)>{
    '22023': (400, '22023'),
    'bad request': (400, 'XX000'),
    'server error': (500, 'XX000'),
    'token refused': (401, 'PGRST301'),
    'not allowed': (403, '42501'),
  };

  List<Map<String, dynamic>> talks() =>
      LinkRustApi.current.sealed.where((m) => m['kind'] == 'talk').toList();

  void open(DoorScene s) {
    expect(s.state.gate, AdminGate.ready, reason: 'the panels stay open');
    expect(
      s.state.failure,
      isNot(isA<DeniedFailure>()),
      reason: 'a door is not the server',
    );
  }

  group('admin door refuses', () {
    for (final e in errors.entries) {
      test(
        'a message refused by the door (${e.key}): cloud next, not sent again, not delivered, a new one arrives by the cloud',
        () async {
          await fast(() async {
            final s = await DoorScene.onDirect();
            s.rig.doorHttp.refusing[send] = e.value;
            final cloudFetches = s.rig.cloudHttp.count(fetch);
            await s.ctrl.sendTalk('one', conv: 'c:1');
            expect(talks().map((m) => m['text']), [
              'one',
            ], reason: 'setup: it went to the door');
            expect(
              s.state.answers.where((a) => a.status == AdminAnswerStatus.sent),
              isEmpty,
            );
            final atOnce = e.value.$1 == 401 || e.value.$1 == 403;
            if (!atOnce) {
              await s.sec(5);
              expect(
                s.rig.tunnel.rail,
                AdminRail.direct,
                reason: 'one failure stays direct',
              );
              expect(talks(), hasLength(1), reason: 'not sent again by itself');
              await s.ctrl.sendTalk('one more', conv: 'c:1');
            }
            final lost = atOnce ? ['one'] : ['one', 'one more'];
            await s.sec(12);
            expect(s.rig.tunnel.rail, AdminRail.cloud);
            expect(
              s.rig.cloudHttp.count(fetch),
              greaterThan(cloudFetches),
              reason: 'the panels go on by the cloud',
            );
            expect(
              talks(),
              hasLength(lost.length),
              reason: 'not sent again by itself',
            );
            expect(
              s.state.answers.where((a) => a.status == AdminAnswerStatus.sent),
              isEmpty,
              reason: 'never shown as delivered',
            );
            open(s);
            final cloudSends = s.rig.cloudHttp.count(send);
            final doorSends = s.rig.doorHttp.count(send);
            await s.ctrl.sendTalk('two', conv: 'c:1');
            expect(talks().map((m) => m['text']), [...lost, 'two']);
            expect(s.rig.cloudHttp.count(send), greaterThan(cloudSends));
            expect(s.rig.doorHttp.count(send), doorSends);
            open(s);
          });
        },
      );
    }

    test('two messages without an answer from the door: cloud next, not sent again', () async {
      await fast(() async {
        final s = await DoorScene.onDirect();
        s.rig.doorHttp.silent.add(send);
        await s.ctrl.sendTalk('one', conv: 'c:1');
        expect(
          s.rig.tunnel.rail,
          AdminRail.direct,
          reason: 'one failure stays direct',
        );
        await s.sec(2);
        await s.ctrl.sendTalk('two', conv: 'c:1');
        await s.sec(12);
        expect(s.rig.tunnel.rail, AdminRail.cloud);
        expect(talks(), hasLength(2));
        expect(
          s.state.answers.where((a) => a.status == AdminAnswerStatus.sent),
          isEmpty,
        );
        open(s);
      });
    });

    for (final e in errors.entries) {
      test(
        'a fetch refused by the door (${e.key}): the polls go on by the cloud',
        () async {
          await fast(() async {
            final s = await DoorScene.onDirect();
            s.rig.doorHttp.refusing[fetch] = e.value;
            final cloudFetches = s.rig.cloudHttp.count(fetch);
            await s.sec(20);
            expect(s.rig.tunnel.rail, AdminRail.cloud);
            expect(
              s.rig.cloudHttp.count(fetch),
              greaterThanOrEqualTo(cloudFetches + 1),
            );
            open(s);
          });
        },
      );
    }

    for (final e in errors.entries) {
      test(
        'the state question refused by the door (${e.key}): cloud, no "denied", no link page',
        () async {
          await fast(() async {
            final s = await DoorScene.onDirect();
            s.rig.doorHttp.refusing[state] = e.value;
            await s.sec(12);
            expect(s.rig.tunnel.rail, AdminRail.cloud);
            open(s);
            await s.ctrl.sendTalk('one', conv: 'c:1');
            expect(talks(), hasLength(1));
            open(s);
          });
        },
      );
    }

    test('the computer takes the address away while the app is open: the owner\'s own message goes by the cloud at once', () async {
      await fast(() async {
        final s = await DoorScene.onDirect();
        s.rig.cloudHttp.endpointRow = null;
        s.rig.doorHttp.refusing[state] = (401, 'PGRST301');
        s.rig.doorHttp.refusing[fetch] = (401, 'PGRST301');
        s.rig.doorHttp.refusing[send] = (401, 'PGRST301');
        await s.sec(12);
        expect(s.rig.tunnel.rail, AdminRail.cloud);
        final cloudSends = s.rig.cloudHttp.count(send);
        await s.ctrl.sendTalk('one', conv: 'c:1');
        expect(s.rig.cloudHttp.count(send), greaterThan(cloudSends));
        expect(talks(), hasLength(1));
        expect(s.state.answers.last.status, isNot(AdminAnswerStatus.notSent));
        open(s);
      });
    });

    for (final all in [false, true]) {
      test(
        'the door refuses ${all ? 'everything' : 'only messages'} with 403: never "denied", also when the direct road is tried again after the wait',
        () async {
          await fast(() async {
            final s = await DoorScene.onDirect();
            s.rig.doorHttp.refusing[send] = (403, '42501');
            if (all) {
              s.rig.doorHttp.refusing[state] = (403, '42501');
              s.rig.doorHttp.refusing[fetch] = (403, '42501');
            }
            await s.ctrl.sendTalk('one', conv: 'c:1');
            for (var i = 0; i < 70; i++) {
              await s.sec(1);
              open(s);
            }
          });
        },
      );
    }

    for (final how in [(401, 'PGRST301'), (403, '42501')]) {
      test(
        'the door refuses a message with ${how.$1}: a network error for the owner, his next press goes by the cloud',
        () async {
          await fast(() async {
            final s = await DoorScene.onDirect();
            s.rig.doorHttp.refusing[send] = how;
            final failure = await s.ctrl.sendTalk('one', conv: 'c:1');
            expect(talks(), hasLength(1), reason: 'setup: it went to the door');
            expect(
              failure,
              isA<NetworkFailure>(),
              reason: 'not sent, and never "denied"',
            );
            open(s);
            final cloudSends = s.rig.cloudHttp.count(send);
            expect(await s.ctrl.sendTalk('one', conv: 'c:1'), isNull);
            expect(s.rig.cloudHttp.count(send), greaterThan(cloudSends));
            open(s);
          });
        },
      );
    }

    test('the direct road comes back after the 30 s', () async {
      await fast(() async {
        final s = await DoorScene.onDirect();
        s.rig.doorHttp.refusing[fetch] = (500, 'XX000');
        await s.sec(12);
        expect(s.rig.tunnel.rail, AdminRail.cloud);
        s.rig.doorHttp.refusing.clear();
        await s.sec(10);
        expect(s.rig.tunnel.rail, AdminRail.cloud);
        await s.sec(40);
        expect(s.rig.tunnel.rail, AdminRail.direct);
      });
    });
  });
}
