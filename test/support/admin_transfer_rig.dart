import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sis/data/crypto/rust/api/admin_file_crypto.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_file_transfer.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const ownUid = '11111111-1111-4111-8111-111111111111';
const bridgeUid = '22222222-2222-4222-8222-222222222222';

enum DecryptMode { ok, throwAfterPartial, wrongSize }

class FakeRustApi implements RustLibApi {
  DecryptMode mode = DecryptMode.ok;
  final List<String> decryptDst = [];
  final List<List<String>> inListingAtDecrypt = [];
  Directory? inDir;
  int plainSize = 0;

  @override
  Future<AdminFileSealed> crateApiAdminFileCryptoAdminFileEncrypt({
    required String srcPath,
    required String dstPath,
    required List<int> key,
    required int dir,
  }) async {
    final srcBytes = await File(srcPath).readAsBytes();
    await File(dstPath).writeAsBytes(srcBytes);
    return AdminFileSealed(
      csize: BigInt.from(adminFileCsize(srcBytes.length)),
      digest: 'a' * 64,
    );
  }

  @override
  Future<BigInt> crateApiAdminFileCryptoAdminFileDecrypt({
    required String srcPath,
    required String dstPath,
    required List<int> key,
    required int dir,
    required BigInt csize,
    required String digest,
  }) async {
    decryptDst.add(dstPath);
    final listing = inDir?.listSync().map((e) => e.path).toList() ?? [];
    inListingAtDecrypt.add(listing);
    switch (mode) {
      case DecryptMode.ok:
        await File(dstPath).writeAsBytes(List<int>.filled(plainSize, 1));
        return BigInt.from(plainSize);
      case DecryptMode.throwAfterPartial:
        await File(dstPath).writeAsBytes(List<int>.filled(3, 1));
        throw Exception('boom');
      case DecryptMode.wrongSize:
        await File(dstPath).writeAsBytes(List<int>.filled(plainSize, 1));
        return BigInt.from(plainSize + 1);
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeAuth implements GoTrueClient {
  @override
  User? get currentUser => User(
    id: ownUid,
    appMetadata: const {},
    userMetadata: const {},
    aud: 'authenticated',
    createdAt: '2026-01-01T00:00:00Z',
  );

  @override
  Session? get currentSession =>
      Session(accessToken: 'tok', tokenType: 'bearer', user: currentUser!);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeBucket implements StorageFileApi {
  final List<String> events;
  FakeBucket(this.events);

  @override
  Future<List<FileObject>> remove(List<String> paths) async {
    for (final p in paths) {
      events.add('remove:$p');
    }
    return <FileObject>[];
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeStorage implements SupabaseStorageClient {
  final List<String> events;
  FakeStorage(this.events);

  @override
  String get url => 'http://127.0.0.1:54321/storage/v1';

  @override
  Map<String, String> get headers => {'apikey': 'k'};

  @override
  StorageFileApi from(String id) => FakeBucket(events);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeSupabase implements SupabaseClient {
  final List<String> events;
  FakeSupabase(this.events);

  @override
  GoTrueClient get auth => FakeAuth();

  @override
  SupabaseStorageClient get storage => FakeStorage(events);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class Rig {
  final Directory tmp = Directory.systemTemp.createTempSync('xfer');
  final Directory picker = Directory.systemTemp.createTempSync('pick');
  final List<String> events = [];
  final List<String> requests = [];
  final FakeRustApi rust = FakeRustApi();
  int status = 200;
  int? bodyLen;
  bool endless = false;

  late final SupabaseAdminFileTransfer transfer = SupabaseAdminFileTransfer(
    FakeSupabase(events),
    root: () async => tmp,
    pickerRoot: () async => picker,
    clock: () => DateTime.fromMillisecondsSinceEpoch(1000000000000),
    httpClient: () => MockClient.streaming((request, body) async {
      await body.drain<void>();
      requests.add('${request.method} ${request.url}');
      return http.StreamedResponse(
        endless
            ? Stream.periodic(Duration.zero, (_) => <int>[7])
            : Stream.value(List<int>.filled(bodyLen ?? 0, 7)),
        status,
      );
    }),
  );

  Directory get inDir => Directory('${tmp.path}/admin_files/in');
  Directory get tmpDir => Directory('${tmp.path}/admin_files/tmp');

  List<String> files(Directory d) =>
      d.existsSync() ? d.listSync().map((e) => e.path).toList() : <String>[];

  AdminFilePointer pointer({int size = 100, String? uid, String? hex}) =>
      AdminFilePointer(
        dir: AdminFileDir.down,
        path: '${uid ?? bridgeUid}/${hex ?? 'ab' * 16}',
        key: base64Encode(List.filled(32, 5)),
        size: size,
        csize: adminFileCsize(size),
        digest: 'a' * 64,
        name: 'f.bin',
        mime: 'application/octet-stream',
        exp: 1000000000 + 86400,
      );

  void dispose() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    if (picker.existsSync()) picker.deleteSync(recursive: true);
  }

  void init() {
    rust.inDir = inDir;
    rust.plainSize = 100;
    bodyLen = adminFileCsize(100);
  }
}
