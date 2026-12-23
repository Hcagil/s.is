import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  List<Map<String, dynamic>> files() =>
      LinkRustApi.current.sealed.where((m) => m['fileId'] != null).toList();

  void allOwn(DoorScene s, List<String> names) {
    expect(
      [for (final u in s.transfer.uploads) u.srcPath],
      [for (final n in names) '/p/$n'],
      reason: 'each file is uploaded once',
    );
    expect(
      [for (final m in files()) m['name']],
      names,
      reason: 'each file message arrives once, in order',
    );
    expect(
      {for (final m in files()) m['fileId']},
      hasLength(names.length),
      reason: 'every file has its own id',
    );
  }

  group('file id uniqueness with a standing clock', () {
    test(
      'three files chosen together with a standing clock: each has its own id',
      () async {
        await fast(() async {
          final s = await DoorScene.onDirect();
          final at = s.now;
          final sent = await Future.wait([
            s.sendFile('a.png'),
            s.sendFile('b.png'),
            s.sendFile('c.png'),
          ]);
          expect(sent, everyElement(isNull));
          expect(s.now, at, reason: 'setup: the clock stood still');
          allOwn(s, ['a.png', 'b.png', 'c.png']);
        });
      },
    );

    test('two files one after the other with a standing clock: each has its own id', () async {
      await fast(() async {
        final s = await DoorScene.onDirect();
        final at = s.now;
        final a = await s.sendFile('a.png');
        final b = await s.sendFile('b.png');
        expect(a, isNull);
        expect(b, isNull);
        expect(s.now, at, reason: 'setup: the clock stood still');
        allOwn(s, ['a.png', 'b.png']);
      });
    });

    test(
      'the clock moves back between two files: each has its own id',
      () async {
        await fast(() async {
          final s = await DoorScene.onDirect();
          final a = await s.sendFile('a.png');
          expect(a, isNull);
          s.now = s.now.subtract(const Duration(milliseconds: 1));
          final b = await s.sendFile('b.png');
          expect(b, isNull);
          s.now = s.now.add(const Duration(milliseconds: 1));
          final c = await s.sendFile('c.png');
          expect(c, isNull);
          allOwn(s, ['a.png', 'b.png', 'c.png']);
        });
      },
    );
  });
}
