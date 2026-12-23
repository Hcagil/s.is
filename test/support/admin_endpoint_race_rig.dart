import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';

final List<int> phoneSecret = List<int>.filled(32, 1);
final List<int> compPub = List<int>.filled(32, 3);

class Sealed {
  final List<int> plaintext;
  final List<int> recipientSecret;
  final List<int> sealerPub;
  final int dir;
  final int epoch;
  final int seq;
  Sealed({
    required this.plaintext,
    required this.recipientSecret,
    required this.sealerPub,
    required this.dir,
    required this.epoch,
    required this.seq,
  });
}

class RaceRustApi implements RustLibApi {
  final Map<int, Sealed> _store = {};

  int _nextId = 1;

  List<int> seal(
    String plaintext, {
    List<int>? fromSecretOf,
    List<int>? toPublic,
    int dir = 2,
    int epoch = 7,
    int seq = 0,
  }) {
    final id = _nextId++;
    _store[id] = Sealed(
      plaintext: utf8.encode(plaintext),
      recipientSecret: phoneSecret,
      sealerPub: fromSecretOf ?? compPub,
      dir: dir,
      epoch: epoch,
      seq: seq,
    );
    return List<int>.filled(1073, id);
  }

  @override
  Uint8List crateApiAdminViewCryptoAdminViewOpen({
    required List<int> mySecret,
    required List<int> peerPublic,
    required int dir,
    required int epoch,
    required BigInt seq,
    required List<int> wire,
  }) {
    if (wire.length != 1073) throw Exception('open failed');
    final id = wire[0];
    final sealed = _store[id];
    if (sealed == null) throw Exception('open failed');
    if (!listEquals(mySecret, sealed.recipientSecret)) {
      throw Exception('open failed');
    }
    if (!listEquals(peerPublic, sealed.sealerPub)) {
      throw Exception('open failed');
    }
    if (dir != sealed.dir) throw Exception('open failed');
    if (epoch != sealed.epoch) throw Exception('open failed');
    if (seq.toInt() != sealed.seq) throw Exception('open failed');
    return Uint8List.fromList(sealed.plaintext);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// In-memory secure storage. After [armPark], the next read takes the stored
/// value, then waits for [release] before answering (a slow storage read).
class ParkingStorage implements FlutterSecureStorage {
  final Map<String, String> data = {};
  bool _armed = false;
  final Completer<void> reached = Completer<void>();
  final Completer<void> _release = Completer<void>();

  void armPark() => _armed = true;
  void release() => _release.complete();

  @override
  dynamic noSuchMethod(Invocation i) {
    final key = i.namedArguments[#key] as String?;
    switch (i.memberName) {
      case #read:
        final value = data[key];
        if (!_armed) return Future<String?>.value(value);
        _armed = false;
        return () async {
          reached.complete();
          await _release.future;
          return value;
        }();
      case #write:
        data[key!] = i.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        data.remove(key);
        return Future<void>.value();
      case #containsKey:
        return Future<bool>.value(data.containsKey(key));
      case #readAll:
        return Future<Map<String, String>>.value(Map.of(data));
      default:
        return super.noSuchMethod(i);
    }
  }
}

class EndpointRig {
  final RaceRustApi fake = RaceRustApi();
  final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  bool holdRead = false;
  ParkingStorage? parkAfterAnswer;
  final Completer<void> reached = Completer<void>();
  final Completer<void> hold = Completer<void>();
  final List<String> otherPaths = [];
  late final SupabaseClient client = SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key',
    httpClient: MockClient(_handle),
  );

  Future<http.Response> _handle(http.Request request) async {
    if (request.url.path.endsWith('/rpc/admin_view_endpoint')) {
      if (holdRead) {
        if (!reached.isCompleted) reached.complete();
        await hold.future;
      }
      final wire = fake.seal(
        jsonEncode({
          'v': 1,
          'k': 'endpoint',
          'u': 'https://door.example.test',
          'x': 'tok-new',
          't': nowSec + 3600,
        }),
        seq: nowSec - 5,
        epoch: 7,
      );
      parkAfterAnswer?.armPark();
      final hex = wire.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      return http.Response(
        jsonEncode([
          {'epoch': 7, 'seq': nowSec - 5, 'body': '\\x$hex'},
        ]),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    otherPaths.add(request.url.path);
    return http.Response(
      '[]',
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }

  AdminKeys keysWith({required bool directRail}) => AdminKeys(
    secret: List<int>.filled(32, 1),
    public: List<int>.filled(32, 2),
    pinned: List<int>.filled(32, 3),
    published: true,
    ownerSet: true,
    pinnedEpoch: 7,
    downEpoch: 7,
    downSeq: 0,
    localDownEpoch: 7,
    localDownSeq: 0,
    directRail: directRail,
    endpoint: AdminEndpoint(
      url: 'https://door.example.test',
      token: 'tok-old',
      exp: nowSec + 3600,
      issued: nowSec - 100,
      epoch: 7,
    ),
  );
}
