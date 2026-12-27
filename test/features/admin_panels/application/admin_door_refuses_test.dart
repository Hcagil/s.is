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
    // a real server names its own code; XX000 is a server fault
    'bad request': (400, 'P0001'),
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
    // A server error is no refusal: the message waits (Q-M-00695, tests below).
    for (final e in errors.entries.where((e) => e.key != 'server error')) {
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

    // Before: not sent again by itself. Now (Q-M-00695, m-2735) it waits and
    // goes again by itself, every try with the same id.
    test('a server error of the door: the message waits, then the cloud gets it, one id', () async {
      await fast(() async {
        final s = await DoorScene.onDirect();
        s.rig.doorHttp.refusing[send] = (500, 'XX000');
        final cloudSends = s.rig.cloudHttp.count(send);
        expect(
          await s.ctrl.sendTalk('one', conv: 'c:1'),
          isNull,
          reason: 'it waits, no failure is shown',
        );
        expect(
          s.state.answers.where((a) => a.status == AdminAnswerStatus.sent),
          isEmpty,
          reason: 'not shown as delivered while it waits',
        );
        await s.sec(40);
        expect(s.rig.cloudHttp.count(send), greaterThan(cloudSends));
        final tries = talks().length;
        await s.sec(60);
        expect(
          talks(),
          hasLength(tries),
          reason: 'the cloud took it: no more tries',
        );
        expect(talks().map((m) => m['text']).toSet(), {'one'});
        expect(
          talks().map((m) => m['answer_id']).toSet(),
          hasLength(1),
          reason: 'every try has the same id',
        );
        expect(
          s.state.answers.where((a) => a.status == AdminAnswerStatus.notSent),
          isEmpty,
        );
        open(s);
      });
    });

    test('two messages without an answer from the door: both wait, then the cloud gets them in order, one id each', () async {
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
        final cloudSends = s.rig.cloudHttp.count(send);
        await s.ctrl.sendTalk('two', conv: 'c:1');
        await s.sec(60);
        expect(s.rig.cloudHttp.count(send), greaterThan(cloudSends + 1));
        final tries = talks().length;
        await s.sec(60);
        expect(
          talks(),
          hasLength(tries),
          reason: 'the cloud took both: no more tries',
        );
        final ids = {for (final m in talks()) m['answer_id']: m['text']};
        expect(ids.values, ['one', 'two'], reason: 'one id each, in order');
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
