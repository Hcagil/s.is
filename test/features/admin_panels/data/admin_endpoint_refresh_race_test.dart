import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';

import '../../../support/admin_endpoint_race_rig.dart';

class HeldCloud implements AdminCloudRepository {
  HeldCloud(this.real);
  final SupabaseAdminPanelsRepository real;

  @override
  Future<Result<AdminStatus?>> status() async =>
      const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 7));

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async =>
      real.fetch(afterId);

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async =>
      real.send(message);

  @override
  Future<int> lastDownSeq(int epoch) async => real.lastDownSeq(epoch);

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async =>
      real.saveLastDownSeq(epoch, seq);

  @override
  Future<void> forget() async => real.forget();

  @override
  Future<void> refreshEndpoint({bool force = false}) async =>
      real.refreshEndpoint(force: force);

  @override
  Future<Result<AdminStatus>> startLink() async => real.startLink();

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async =>
      real.confirmLink(shownCode);
}

class RaceRail implements AdminDirectRail {
  RaceRail(this.direct);
  final AdminPanelsRepository direct;
  AdminRail next = AdminRail.cloud;
  bool callReread = false;
  AdminRail _rail = AdminRail.cloud;

  @override
  AdminRail get rail => _rail;

  @override
  AdminPanelsRepository? get repo => _rail == AdminRail.direct ? direct : null;

  @override
  SupabaseClient? get client => null;

  @override
  AdminEndpoint? get endpoint => null;

  @override
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  }) async {
    if (callReread) await rereadEndpoint();
    _rail = next;
    return next;
  }

  @override
  Future<bool> savedRailDiffers(AdminRail rail) async => false;

  @override
  Future<void> reset() async => _rail = AdminRail.cloud;

  @override
  Future<void> drop() async => _rail = AdminRail.cloud;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EndpointRig rig;
  late AdminKeyStore store;
  late RaceRail rail;
  late SwitchingAdminPanelsRepository repo;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    rig = EndpointRig();
    RustLib.initMock(api: rig.fake);
    store = AdminKeyStore();
    final real = SupabaseAdminPanelsRepository(rig.client, store);
    rail = RaceRail(SupabaseAdminPanelsRepository(rig.client, store));
    repo = SwitchingAdminPanelsRepository(HeldCloud(real), rail);
  });

  tearDown(() async {
    RustLib.dispose();
  });

  test(
    'cloud rail: a down number saved during the endpoint read is kept',
    () async {
      await store.save(rig.keysWith(directRail: false));
      rail.next = AdminRail.cloud;
      rail.callReread = true;
      rig.holdRead = true;
      final st = repo.status();
      await rig.reached.future.timeout(const Duration(seconds: 5));
      await repo.saveLastDownSeq(7, 9).timeout(const Duration(seconds: 5));
      rig.hold.complete();
      await st.timeout(const Duration(seconds: 5));
      final k = (await store.load())!;
      expect(k.downEpoch, 7);
      expect(k.downSeq, 9, reason: 'saved during the endpoint read');
      expect(k.endpoint?.token, 'tok-new');
      expect(k.directRail, false);
    },
  );

  test('switching from the direct rail: down number and rail flag saved during the endpoint read are kept', () async {
    await store.save(rig.keysWith(directRail: true));
    rail.next = AdminRail.direct;
    rail.callReread = false;
    await repo.status();
    rail.callReread = true;
    rig.holdRead = true;
    final st = repo.status();
    await rig.reached.future.timeout(const Duration(seconds: 5));
    await repo.saveLastDownSeq(7, 9).timeout(const Duration(seconds: 5));
    rig.hold.complete();
    await st.timeout(const Duration(seconds: 5));
    final k = (await store.load())!;
    expect(k.downEpoch, 7);
    expect(k.downSeq, 9, reason: 'saved during the endpoint read');
    expect(k.directRail, false, reason: 'the save moved the flag to cloud');
    expect(k.endpoint?.token, 'tok-new');
    expect((await store.load())!.downSeq, 9, reason: 'control: save landed');
  });

  test(
    'control: the endpoint is refreshed when nothing else is saved',
    () async {
      await store.save(rig.keysWith(directRail: false));
      rail.callReread = true;
      await repo.status();
      final k = (await store.load())!;
      expect(k.endpoint?.token, 'tok-new');
      expect(k.downSeq, 0);
    },
  );

  group('storage read parked after the endpoint answer', () {
    late ParkingStorage storage;
    late AdminKeyStore pStore;
    late SwitchingAdminPanelsRepository pRepo;

    setUp(() {
      storage = ParkingStorage();
      rig.parkAfterAnswer = storage;
      pStore = AdminKeyStore(storage);
      final real = SupabaseAdminPanelsRepository(rig.client, pStore);
      rail = RaceRail(SupabaseAdminPanelsRepository(rig.client, pStore));
      rail.callReread = true;
      pRepo = SwitchingAdminPanelsRepository(HeldCloud(real), rail);
    });

    test(
      'a down number saved while the key record read is parked is kept',
      () async {
        await pStore.save(rig.keysWith(directRail: false));
        final st = pRepo.status();
        await storage.reached.future.timeout(const Duration(seconds: 5));
        await pRepo.saveLastDownSeq(7, 9).timeout(const Duration(seconds: 5));
        storage.release();
        await st.timeout(const Duration(seconds: 5));
        final k = (await pStore.load())!;
        expect(k.downSeq, 9, reason: 'saved during the parked read');
        expect(k.endpoint?.token, 'tok-new');
      },
    );

    test('forget during the parked key record read stays forgotten', () async {
      await pStore.save(rig.keysWith(directRail: false));
      final st = pRepo.status();
      await storage.reached.future.timeout(const Duration(seconds: 5));
      await pRepo.forget().timeout(const Duration(seconds: 5));
      storage.release();
      await st.timeout(const Duration(seconds: 5));
      expect(await pStore.load(), isNull, reason: 'forget must win');
    });
  });
}
