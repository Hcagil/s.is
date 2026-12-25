import 'dart:convert';
import 'dart:typed_data';

import 'package:sis/data/crypto/rust/api/admin_view_crypto.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:sis/features/admin_panels/data/admin_tunnel.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/switching_admin_panels_repository.dart';

import 'admin_endpoint_race_rig.dart';
import 'admin_road_http.dart';

/// Crypto stand-in that can also make a key pair, a code and a sealed body.
class LinkRustApi extends RaceRustApi {
  LinkRustApi() {
    current = this;
  }

  /// Every message the phone sealed, in order (read from the plain text).
  final List<Map<String, dynamic>> sealed = [];

  void _record(Invocation i) {
    for (final v in i.namedArguments.values) {
      if (v is! List<int>) continue;
      final text = utf8.decode(v, allowMalformed: true);
      final end = text.lastIndexOf('}');
      if (!text.startsWith('{') || end < 0) continue;
      sealed.add(
        jsonDecode(text.substring(0, end + 1)) as Map<String, dynamic>,
      );
    }
  }

  /// The one the running test gave to RustLib.initMock.
  static late LinkRustApi current;

  @override
  dynamic noSuchMethod(Invocation i) {
    final name = i.memberName.toString();
    if (name.contains('AdminViewGenerateKeypair')) {
      return AdminViewKeyPair(
        secret: Uint8List.fromList(List<int>.filled(32, 1)),
        public: Uint8List.fromList(List<int>.filled(32, 2)),
      );
    }
    if (name.contains('AdminViewCode')) return '1' * 60;
    if (name.contains('AdminViewSeal')) {
      _record(i);
      return Uint8List.fromList(List<int>.filled(1073, 9));
    }
    return super.noSuchMethod(i);
  }
}

/// The production wiring over two fake servers, with the real tunnel between.
class DoorRig {
  DoorRig({this.probeLimit = const Duration(seconds: 5)});

  /// How long one test call to the door may take (the app itself uses 3 s).
  final Duration probeLimit;

  final EndpointRig base = EndpointRig();
  final AdminKeyStore store = AdminKeyStore(ParkingStorage());
  final RoadHttp cloudHttp = RoadHttp();
  final RoadHttp doorHttp = RoadHttp();
  late int nowSec = base.nowSec;
  late final cloudClient = cloudHttp.client('https://cloud.example.test', 'tok-cloud');
  late final SupabaseAdminPanelsRepository cloud =
      SupabaseAdminPanelsRepository(
        cloudClient,
        store,
      );
  late final AdminTunnel tunnel = AdminTunnel(
    store,
    timeout: probeLimit,
    nowSec: () => nowSec,
    build: (e) => doorHttp.client(e.url, e.token),
  );
  late final SwitchingAdminPanelsRepository repo =
      SwitchingAdminPanelsRepository(cloud, tunnel);

  /// Saves a linked phone that holds an endpoint; the cloud serves the same one.
  /// Call it after RustLib.initMock(api: LinkRustApi()).
  Future<void> saveKeys({
    bool ownerSet = true,
    bool directRail = false,
    String? token,
    bool pinned = true,
  }) {
    final k = base.keysWith(directRail: directRail);
    final e = k.endpoint!;
    final wire = LinkRustApi.current.seal(
      jsonEncode({
        'v': 1,
        'k': 'endpoint',
        'u': e.url,
        'x': token ?? e.token,
        't': e.exp,
      }),
      seq: e.issued,
      epoch: e.epoch,
    );
    final hex = wire.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    cloudHttp.endpointRow = () => jsonEncode([
      {'epoch': e.epoch, 'seq': e.issued, 'body': '\\x$hex'},
    ]);
    return store.save(
      AdminKeys(
        secret: k.secret,
        public: k.public,
        pinned: pinned ? k.pinned : null,
        published: k.published,
        ownerSet: ownerSet,
        pinnedEpoch: k.pinnedEpoch,
        downEpoch: k.downEpoch,
        downSeq: k.downSeq,
        localDownEpoch: k.localDownEpoch,
        localDownSeq: k.localDownSeq,
        directRail: k.directRail,
        endpoint: AdminEndpoint(
          url: e.url,
          token: token ?? e.token,
          exp: e.exp,
          issued: e.issued,
          epoch: e.epoch,
        ),
      ),
    );
  }

  /// The computer has a new key: the cloud serves it, the phone does not have it yet.
  void cloudServes(String token) {
    final e = base.keysWith(directRail: false).endpoint!;
    final wire = LinkRustApi.current.seal(
      jsonEncode({'v': 1, 'k': 'endpoint', 'u': e.url, 'x': token, 't': e.exp}),
      seq: e.issued + 1,
      epoch: e.epoch,
    );
    final hex = wire.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    cloudHttp.endpointRow = () => jsonEncode([
      {'epoch': e.epoch, 'seq': e.issued + 1, 'body': '\\x$hex'},
    ]);
  }
}
