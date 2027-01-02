import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_scene.dart';
import '../../../support/admin_door_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const send = 'admin_view_send';

  List<Map<String, dynamic>> talks() =>
      LinkRustApi.current.sealed.where((m) => m['kind'] == 'talk').toList();

  final offs = <String, void Function(DoorScene)>{
    'no answer': (s) => s.rig.doorHttp.dead = true,
    'no way there': (s) => s.rig.doorHttp.cut = true,
  };

  Future<int> until(DoorScene s, bool Function() done) async {
    var n = 0;
    while (!done() && n < 120) {
      await s.sec(1);
      n++;
    }
    expect(done(), isTrue, reason: 'within 120 s');
    return n;
  }

  Future<void> byCloudOnce(DoorScene s, String text) async {
    final cloud = s.rig.cloudHttp.count(send);
    final door = s.rig.doorHttp.count(send);
    final sealed = talks().length;
    // The app's own "resync" questions go out by the same road: not counted.
    int others() =>
        LinkRustApi.current.sealed.where((m) => m['kind'] != 'talk').length;
    final before = others();
    await s.ctrl.sendTalk(text, conv: 'c:1');
    await s.sec(8);
    expect(talks().length, sealed + 1, reason: 'made once');
    expect(talks().last['text'], text);
    expect(
      s.rig.cloudHttp.count(send) - (others() - before),
      cloud + 1,
      reason: 'the cloud got it once',
    );
    expect(s.rig.doorHttp.count(send), door);
  }

  for (final e in offs.entries) {
    test(
      '${e.key}: the app reaches the cloud by itself and a text arrives once',
      () async {
        await fast(() async {
          final s = await DoorScene.onDirect(
            probeLimit: const Duration(seconds: 3),
          );
          await s.sec(2);
          e.value(s);
          final n = await until(s, () => s.rig.tunnel.rail == AdminRail.cloud);
          debugPrint('MEASURED idle, ${e.key}: $n s to the cloud');
          await s.sec(8);
          await byCloudOnce(s, 'one');
        });
      },
    );

    // Before: he was told that it was not sent. Now (Q-M-00695, m-2735) it
    // waits and goes by itself, every try with the same id.
    test('${e.key}: a text sent at that moment waits and the cloud gets it once', () async {
      await fast(() async {
        final s = await DoorScene.onDirect(
          probeLimit: const Duration(seconds: 3),
        );
        e.value(s);
        var ended = false;
        Object? told;
        unawaited(
          s.ctrl.sendTalk('one', conv: 'c:1').then((r) {
            told = r;
            ended = true;
          }),
        );
        final n = await until(s, () => ended);
        final m = await until(s, () => s.rig.tunnel.rail == AdminRail.cloud);
        debugPrint(
          'MEASURED send, ${e.key}: the send ended after $n s, on the cloud after ${n + m} s',
        );
        await s.sec(60);
        expect(
          talks().map((m) => m['answer_id']).toSet(),
          hasLength(1),
          reason: 'every try has the same id',
        );
        expect(
          s.rig.cloudHttp.count(send),
          greaterThan(0),
          reason: 'it went by itself',
        );
        final tries = talks().length;
        await s.sec(60);
        expect(
          talks(),
          hasLength(tries),
          reason: 'the cloud took it: no more tries',
        );
        expect(told, isNull, reason: 'it waits: no failure is shown');
        expect(
          s.state.answers.where((a) => a.status == AdminAnswerStatus.sent),
          isEmpty,
          reason: 'never shown as delivered',
        );
        expect(
          s.state.failure == null || s.state.failure is! DeniedFailure,
          isTrue,
        );
        await byCloudOnce(s, 'two');
      });
    });
  }
}
