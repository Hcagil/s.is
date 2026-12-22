import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DoorRig rig;

  setUp(() async {
    RustLib.initMock(api: LinkRustApi());
    rig = DoorRig();
    await rig.saveKeys();
  });

  tearDown(() => RustLib.dispose());

  Future<AdminRail> choose() => rig.tunnel.choose(
    const AdminStatus(AdminLinkPhase.linked, epoch: 7),
    rereadEndpoint: () async {},
  );

  test('a second probe of the same door keeps the first client', () async {
    await choose();
    final first = rig.tunnel.client;
    expect(first, isNotNull);
    expect(await choose(), AdminRail.direct);
    expect(rig.tunnel.client, same(first));
    expect(
      rig.doorHttp.count('admin_view_state'),
      2,
      reason: 'control: probed twice',
    );
  });

  test('two overlapping probes of the same door keep the client that was taken first', () async {
    rig.doorHttp.slow['admin_view_state'] = const Duration(milliseconds: 50);
    final one = choose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final two = choose();
    expect(await one, AdminRail.direct);
    final first = rig.tunnel.client;
    expect(first, isNotNull);
    expect(await two, AdminRail.direct);
    expect(rig.tunnel.client, same(first));
    expect(
      rig.doorHttp.count('admin_view_state'),
      2,
      reason: 'control: both probed',
    );
  });
}
