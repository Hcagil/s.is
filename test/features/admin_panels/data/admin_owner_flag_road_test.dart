import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DoorRig rig;
  const setKey = 'admin_view_set_phone_key';

  Future<bool> flag() async => (await rig.store.load())!.ownerSet;

  setUp(() async {
    RustLib.initMock(api: LinkRustApi());
    rig = DoorRig();
    await rig.saveKeys(ownerSet: false);
  });

  tearDown(() {
    RustLib.dispose();
  });

  test('the cloud call fails once and the direct one would succeed: the flag stays unsaved and the next cloud status asks the cloud again', () async {
    rig.cloudHttp.failing.add(setKey);
    await rig.repo.status();

    expect(
      rig.cloudHttp.count(setKey),
      1,
      reason: 'setup: the cloud was asked and failed',
    );
    expect(
      rig.tunnel.rail,
      AdminRail.direct,
      reason: 'setup: the direct road is up',
    );
    await rig.repo.fetch(0);
    await rig.repo.send({'kind': 'resync'});
    expect(
      rig.doorHttp.count('admin_view_fetch'),
      1,
      reason: 'setup: the direct road was used',
    );
    expect(await flag(), isFalse, reason: 'only the cloud may save the flag');

    rig.cloudHttp.failing.clear();
    await rig.repo.status();

    expect(rig.cloudHttp.count(setKey), 2, reason: 'the cloud is asked again');
    expect(await flag(), isTrue);
  });

  test('guard: a cloud success saves the flag once', () async {
    await rig.repo.status();

    expect(rig.tunnel.rail, AdminRail.direct);
    expect(await flag(), isTrue);

    await rig.repo.status();

    expect(rig.cloudHttp.count(setKey), 1);
    expect(rig.doorHttp.count(setKey), 0);
  });
}
