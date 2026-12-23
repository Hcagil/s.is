import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';
import 'package:fake_async/fake_async.dart';

import '../../../support/admin_endpoint_race_rig.dart';

String _hex(int byte) => '\\x${byte.toRadixString(16).padLeft(2, '0') * 32}';

/// The cloud's link row: epoch 7 and the two public keys of EndpointRig.
final String linkRow = jsonEncode([
  {'epoch': 7, 'phone_pub': _hex(2), 'computer_pub': _hex(3)},
]);

/// SendRustApi that returns a dummy AdminViewSeal when requested.
class SendRustApi extends RaceRustApi {
  @override
  dynamic noSuchMethod(Invocation i) =>
      i.memberName.toString().contains('AdminViewSeal')
      ? Uint8List.fromList(List<int>.filled(1073, 9))
      : super.noSuchMethod(i);
}

/// RaceRail unchanged from the reference test.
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

/// SlowDoor simulates a door that may never answer.
class SlowDoor {
  SlowDoor(this.answerAfter);
  final Duration? answerAfter;
  int requests = 0;
  late final SupabaseClient client = SupabaseClient(
    'https://door.example.test',
    'tok-old',
    httpClient: MockClient((req) async {
      requests++;
      final wait = answerAfter;
      if (wait == null) {
        await Completer<void>().future;
      } else {
        await Future<void>.delayed(wait);
      }
      return http.Response(
        '{"code":"XX000","message":"x","details":null,"hint":null}',
        500,
        headers: {'content-type': 'application/json'},
        request: req,
      );
    }),
  );
}

/// Cloud client that answers admin_view_state with a good probe.
SupabaseClient cloudClient() {
  return SupabaseClient(
    'https://cloud.example.test',
    'tok-cloud',
    httpClient: MockClient((req) async {
      if (req.url.path.endsWith('/rpc/admin_view_state')) {
        return http.Response(
          linkRow,
          200,
          headers: {'content-type': 'application/json'},
          request: req,
        );
      }
      if (req.url.path.endsWith('/rpc/admin_view_set_phone_key')) {
        return http.Response(
          '7',
          200,
          headers: {'content-type': 'application/json'},
          request: req,
        );
      }
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
        request: req,
      );
    }),
  );
}

/// Rig that sets up the environment for the tests.
class Rig {
  final EndpointRig base = EndpointRig();
  final AdminKeyStore store = AdminKeyStore(ParkingStorage());
  late final SlowDoor door;
  late final SupabaseAdminPanelsRepository cloud;
  late final RaceRail rail;
  late final SwitchingAdminPanelsRepository repo;
  Result<AdminSentRef?>? sent;

  Rig(FakeAsync a, Duration? answerAfter, {bool ownerSet = true}) {
    door = SlowDoor(answerAfter);
    cloud = SupabaseAdminPanelsRepository(cloudClient(), store);
    rail = RaceRail(SupabaseAdminPanelsRepository(door.client, store))
      ..next = AdminRail.direct;
    repo = SwitchingAdminPanelsRepository(cloud, rail);
    final k = base.keysWith(directRail: true);
    unawaited(
      store.save(
        AdminKeys(
          secret: k.secret,
          public: k.public,
          pinned: k.pinned,
          published: k.published,
          ownerSet: ownerSet,
          pinnedEpoch: k.pinnedEpoch,
          downEpoch: k.downEpoch,
          downSeq: k.downSeq,
          localDownEpoch: k.localDownEpoch,
          localDownSeq: k.localDownSeq,
          directRail: k.directRail,
          endpoint: k.endpoint,
        ),
      ),
    );
    a.flushMicrotasks();
    unawaited(
      rail.choose(
        const AdminStatus(AdminLinkPhase.linked, epoch: 7),
        rereadEndpoint: () async {},
      ),
    );
    a.flushMicrotasks();
    expect(rail.rail, AdminRail.direct);
    unawaited(repo.send({'kind': 'resync'}).then((r) => sent = r));
    a.flushMicrotasks();
    expect(
      door.requests,
      1,
      reason: 'precondition: the send reached the direct road',
    );
    expect(sent, isNull, reason: 'precondition: the send still waits');
  }

  bool? ownerSetNow(FakeAsync a) {
    AdminKeys? k;
    unawaited(store.load().then((v) => k = v));
    a.flushMicrotasks();
    return k?.ownerSet;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    RustLib.initMock(api: SendRustApi());
  });
  tearDown(() async {
    RustLib.dispose();
  });

  const minute = Duration(seconds: 60);

  test('a send that gets no answer ends as a failure within 60 s', () {
    fakeAsync((a) {
      final r = Rig(a, null);
      a.elapse(minute);
      expect(r.sent, isA<Err<AdminSentRef?>>());
    });
  });

  test('a wipe that waits behind the hung send goes through within 60 s', () {
    fakeAsync((a) {
      final r = Rig(a, null);
      var done = false;
      unawaited(r.repo.forget().then((_) => done = true));
      a.elapse(minute);
      expect(done, isTrue);
      AdminKeys? left;
      unawaited(r.store.load().then((k) => left = k));
      a.flushMicrotasks();
      expect(left, isNull);
    });
  });

  test('a cloud status that saves the owner flag goes through within 60 s of a hung send', () {
    fakeAsync((a) {
      final r = Rig(a, null, ownerSet: false);
      Result<AdminStatus?>? st;
      unawaited(r.cloud.status().then((s) => st = s));
      a.elapse(minute);
      expect(st, isA<Ok<AdminStatus?>>());
      expect(r.ownerSetNow(a), isTrue, reason: 'the owner flag was saved');
    });
  });

  test('a down number save that waits behind the hung send goes through within 60 s', () {
    fakeAsync((a) {
      final r = Rig(a, null);
      var done = false;
      unawaited(r.repo.saveLastDownSeq(7, 9).then((_) => done = true));
      a.elapse(minute);
      expect(done, isTrue);
      int? seq;
      unawaited(r.repo.lastDownSeq(7).then((v) => seq = v));
      a.flushMicrotasks();
      expect(seq, 9);
    });
  });

  test('guard: when the direct road answers an error after 2 s the send fails and the waiting number is saved', () {
    fakeAsync((a) {
      final r = Rig(a, const Duration(seconds: 2), ownerSet: false);
      var done = false;
      unawaited(r.repo.saveLastDownSeq(7, 9).then((_) => done = true));
      a.elapse(const Duration(seconds: 5));
      expect(r.sent, isA<Err<AdminSentRef?>>());
      expect(done, isTrue);
      int? seq;
      unawaited(r.repo.lastDownSeq(7).then((v) => seq = v));
      a.flushMicrotasks();
      expect(seq, 9);
    });
  });

  test('guard: when the direct road answers an error after 2 s a waiting cloud status saves the owner flag', () {
    fakeAsync((a) {
      final r = Rig(a, const Duration(seconds: 2), ownerSet: false);
      Result<AdminStatus?>? st;
      unawaited(r.cloud.status().then((s) => st = s));
      a.elapse(const Duration(seconds: 5));
      expect(st, isA<Ok<AdminStatus?>>());
      expect(r.ownerSetNow(a), isTrue);
    });
  });
}
