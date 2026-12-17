@Tags(['integration'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _pw = 'int-pw';

SupabaseClient _plain() => SupabaseClient(
  _url,
  _key,
  authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
);

Future<SupabaseClient> _signedIn(String email) async {
  final c = _plain();
  await c.auth.signInWithPassword(email: email, password: _pw);
  expect(await c.rpc('activate_session'), isTrue);
  return c;
}

String _name() {
  final hex = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
  return hex.padLeft(32, '0');
}

late SupabaseClient owner;
late SupabaseClient bridge;
late SupabaseClient member;
late SupabaseClient anon;

final Uint8List bytes = Uint8List.fromList(List.generate(40, (i) => i * 3));

void main() {
  setUpAll(() async {
    HttpOverrides.global = null;
    owner = await _signedIn('avowner@sis.test');
    bridge = await _signedIn('avbridge@sis.test');
    member = await _signedIn('avmember@sis.test');
    anon = _plain();
  });

  tearDownAll(() async {
    for (final c in [owner, bridge, member, anon]) {
      await c.dispose();
    }
  });

  test('owner uploads ciphertext, bridge reads it byte for byte', () async {
    final ownerUid = owner.auth.currentUser!.id;
    final fileName = _name();
    final path = '$ownerUid/$fileName';
    await owner.storage
        .from('admin-files')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
          ),
        );
    addTearDown(() async {
      await owner.storage.from('admin-files').remove([path]);
    });

    final downloaded = await bridge.storage.from('admin-files').download(path);
    expect(downloaded, equals(bytes));

    final list = await bridge.storage.from('admin-files').list(path: ownerUid);
    expect(list.map((e) => e.name).toList(), contains(fileName));
  });

  test('bridge deletes the owner file', () async {
    final ownerUid = owner.auth.currentUser!.id;
    final fileName = _name();
    final path = '$ownerUid/$fileName';
    await owner.storage
        .from('admin-files')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
          ),
        );
    addTearDown(() async {
      await owner.storage.from('admin-files').remove([path]);
    });

    final removed = await bridge.storage.from('admin-files').remove([path]);
    expect(removed.length, 1);

    await expectLater(
      () => owner.storage.from('admin-files').download(path),
      throwsA(isA<StorageException>()),
    );
  });

  test('third user cannot read, list or delete', () async {
    final ownerUid = owner.auth.currentUser!.id;
    final fileName = _name();
    final path = '$ownerUid/$fileName';
    await owner.storage
        .from('admin-files')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
          ),
        );
    addTearDown(() async {
      await owner.storage.from('admin-files').remove([path]);
    });

    await expectLater(
      () => member.storage.from('admin-files').download(path),
      throwsA(isA<StorageException>()),
    );

    final list = await member.storage.from('admin-files').list(path: ownerUid);
    expect(list.map((e) => e.name).toList(), isNot(contains(fileName)));

    final removed = await member.storage.from('admin-files').remove([path]);
    expect(removed, isEmpty);

    // Own folder, well-formed name: only the role gate can refuse it.
    await expectLater(
      () => member.storage
          .from('admin-files')
          .uploadBinary(
            '${member.auth.currentUser!.id}/${_name()}',
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
            ),
          ),
      throwsA(isA<StorageException>()),
    );

    final downloaded = await bridge.storage.from('admin-files').download(path);
    expect(downloaded, equals(bytes));
  });

  test('anon cannot read, list, delete or upload', () async {
    final ownerUid = owner.auth.currentUser!.id;
    final fileName = _name();
    final path = '$ownerUid/$fileName';
    await owner.storage
        .from('admin-files')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            contentType: 'application/octet-stream',
          ),
        );
    addTearDown(() async {
      await owner.storage.from('admin-files').remove([path]);
    });

    await expectLater(
      () => anon.storage.from('admin-files').download(path),
      throwsA(isA<StorageException>()),
    );

    final list = await anon.storage.from('admin-files').list(path: ownerUid);
    expect(list.map((e) => e.name).toList(), isNot(contains(fileName)));

    final removed = await anon.storage.from('admin-files').remove([path]);
    expect(removed, isEmpty);

    await expectLater(
      () => anon.storage
          .from('admin-files')
          .uploadBinary(
            '$ownerUid/${_name()}',
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
            ),
          ),
      throwsA(isA<StorageException>()),
    );

    final downloaded = await bridge.storage.from('admin-files').download(path);
    expect(downloaded, equals(bytes));
  });

  test('upload with a wrong name shape is refused', () async {
    final ownerUid = owner.auth.currentUser!.id;
    final wrongPath = '$ownerUid/not-hex';
    await expectLater(
      () => owner.storage
          .from('admin-files')
          .uploadBinary(
            wrongPath,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
            ),
          ),
      throwsA(isA<StorageException>()),
    );

    final bridgeUid = bridge.auth.currentUser!.id;
    final crossPath = '$bridgeUid/${_name()}';
    await expectLater(
      () => owner.storage
          .from('admin-files')
          .uploadBinary(
            crossPath,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
            ),
          ),
      throwsA(isA<StorageException>()),
    );
  });
}
