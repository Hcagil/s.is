import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';

/// The requests of these steps at ecf908c0, the version before the direct road
/// (recorded there with the same RoadHttp).
const expected = <String>[
  '# link',
  'admin_view_state',
  'admin_view_set_phone_key p_pub=#',
  'admin_view_state',
  'admin_view_state',
  'admin_view_state',
  'admin_view_state',
  '# status',
  'admin_view_state',
  '# fetch',
  'admin_view_state',
  'admin_view_fetch p_after_id=0',
  '# send',
  'admin_view_state',
  'admin_view_send p_body=# p_epoch=7 p_kind=other p_seq=1',
  '# history',
  'admin_view_state',
  'admin_view_send p_body=# p_epoch=7 p_kind=other p_seq=2',
  '# wipe',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  test('a phone without an endpoint sends the same requests as before the direct road, plus one endpoint read', () async {
    final rig = DoorRig();
    final repo = rig.repo;
    final log = rig.cloudHttp.log;

    log.add('# link');
    expect(await repo.startLink(), isA<Ok<AdminStatus>>());
    final st = ((await repo.status()) as Ok<AdminStatus?>).value!;
    expect(st.phase, AdminLinkPhase.confirm);
    expect(await repo.confirmLink(st.code!), isA<Ok<AdminStatus>>());

    log.add('# status');
    expect(await repo.status(), isA<Ok<AdminStatus?>>());

    log.add('# fetch');
    expect(await repo.fetch(0), isA<Ok<Object?>>());

    log.add('# send');
    expect(
      await repo.send({'kind': 'talk', 'text': 'hello', 'conv': 'c:1'}),
      isA<Ok<Object?>>(),
    );

    log.add('# history');
    expect(
      await repo.send({'kind': 'history', 'conv': 'c:1'}),
      isA<Ok<Object?>>(),
    );

    log.add('# wipe');
    await repo.forget();
    expect(await rig.store.load(), isNull);

    const extra = 'admin_view_endpoint';
    expect(rig.doorHttp.calls, isEmpty);
    expect(log.where((l) => l != extra), expected);
    expect(log.where((l) => l == extra), hasLength(1));
  });
}
