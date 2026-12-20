import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_file_transfer.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../support/admin_transfer_rig.dart';

class _FailingFile implements File {
  final File _real;
  _FailingFile(this._real);

  @override
  String get path => _real.path;
  @override
  File get absolute => _real.absolute;
  @override
  Uri get uri => _real.uri;
  @override
  Future<String> resolveSymbolicLinks() => _real.resolveSymbolicLinks();
  @override
  String resolveSymbolicLinksSync() => _real.resolveSymbolicLinksSync();
  @override
  Directory get parent => _real.parent;
  @override
  Future<bool> exists() => _real.exists();
  @override
  bool existsSync() => _real.existsSync();
  @override
  Future<FileStat> stat() => _real.stat();
  @override
  FileStat statSync() => _real.statSync();
  @override
  Future<int> length() => _real.length();
  @override
  int lengthSync() => _real.lengthSync();
  @override
  String toString() => _real.toString();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) {
    _Overrides.deleteHits++;
    return Future<FileSystemEntity>.error(
      FileSystemException(
        'Deletion failed',
        path,
        const OSError('Permission denied', 13),
      ),
    );
  }

  @override
  void deleteSync({bool recursive = false}) {
    _Overrides.deleteHits++;
    throw FileSystemException(
      'Deletion failed',
      path,
      const OSError('Permission denied', 13),
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FailingDir implements Directory {
  final Directory _real;
  _FailingDir(this._real);

  @override
  String get path => _real.path;
  @override
  Directory get absolute => _real.absolute;
  @override
  Uri get uri => _real.uri;
  @override
  Future<String> resolveSymbolicLinks() => _real.resolveSymbolicLinks();
  @override
  String resolveSymbolicLinksSync() => _real.resolveSymbolicLinksSync();
  @override
  Directory get parent => _real.parent;
  @override
  Future<bool> exists() => _real.exists();
  @override
  bool existsSync() => _real.existsSync();
  @override
  Future<FileStat> stat() => _real.stat();
  @override
  FileStat statSync() => _real.statSync();
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => _real.list(recursive: recursive, followLinks: followLinks);
  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => _real.listSync(recursive: recursive, followLinks: followLinks);
  @override
  Future<Directory> create({bool recursive = false}) =>
      _real.create(recursive: recursive);
  @override
  void createSync({bool recursive = false}) =>
      _real.createSync(recursive: recursive);
  @override
  String toString() => _real.toString();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) {
    _Overrides.deleteHits++;
    return Future<FileSystemEntity>.error(
      FileSystemException(
        'Deletion failed',
        path,
        const OSError('Permission denied', 13),
      ),
    );
  }

  @override
  void deleteSync({bool recursive = false}) {
    _Overrides.deleteHits++;
    throw FileSystemException(
      'Deletion failed',
      path,
      const OSError('Permission denied', 13),
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final class _Overrides extends IOOverrides {
  static int deleteHits = 0;
  final String targetFile;
  final String targetDirPrefix;

  _Overrides(this.targetFile, this.targetDirPrefix);

  bool shouldFail(String p) {
    if (p == targetFile) return true;
    if (p.startsWith(targetDirPrefix)) return true;
    return false;
  }

  @override
  File createFile(String p) {
    if (shouldFail(p)) return _FailingFile(super.createFile(p));
    return super.createFile(p);
  }

  @override
  Directory createDirectory(String p) {
    if (shouldFail(p)) return _FailingDir(super.createDirectory(p));
    return super.createDirectory(p);
  }
}

class _ThrowingBucket implements StorageFileApi {
  final List<String> events;
  int hits = 0;
  _ThrowingBucket(this.events);

  @override
  Future<List<FileObject>> remove(List<String> paths) async {
    hits++;
    throw StorageException('denied', statusCode: '403');
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _ThrowingStorage implements SupabaseStorageClient {
  final List<String> events;
  final _ThrowingBucket bucket;
  _ThrowingStorage(this.events) : bucket = _ThrowingBucket(events);

  @override
  String get url => 'http://127.0.0.1:54321/storage/v1';

  @override
  Map<String, String> get headers => {'apikey': 'k'};

  @override
  StorageFileApi from(String id) => bucket;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _ThrowingSupabase implements SupabaseClient {
  final List<String> events;
  final _ThrowingStorage storageClient;
  _ThrowingSupabase(this.events) : storageClient = _ThrowingStorage(events);

  @override
  GoTrueClient get auth => FakeAuth();

  @override
  SupabaseStorageClient get storage => storageClient;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late Rig rig;

  setUp(() {
    rig = Rig()..init();
    RustLib.initMock(api: rig.rust);
    _Overrides.deleteHits = 0;
  });

  tearDown(() {
    RustLib.dispose();
    rig.dispose();
  });

  group('deleteFile', () {
    test('D1 deleteFile reports a failed delete', () async {
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Ok<String>>());
      final path = (r as Ok<String>).value;
      final overrides = _Overrides(path, '${rig.tmp.path}/admin_files');
      Object? err;
      await IOOverrides.runWithIOOverrides(() async {
        try {
          await rig.transfer.deleteFile(path);
        } catch (e) {
          err = e;
        }
      }, overrides);
      expect(_Overrides.deleteHits, greaterThanOrEqualTo(1));
      expect(
        err,
        isA<Failure>(),
        reason: 'a failed delete must reach the caller',
      );
      expect(File(path).existsSync(), isTrue);
    });

    test('D2 deleteFile control: a plain delete succeeds', () async {
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Ok<String>>());
      final path = (r as Ok<String>).value;
      await rig.transfer.deleteFile(path);
      expect(File(path).existsSync(), isFalse);
    });
  });

  group('wipe', () {
    test('W1 wipe reports a failed folder delete', () async {
      await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      final overrides = _Overrides(
        '${rig.tmp.path}/admin_files',
        '${rig.tmp.path}/admin_files',
      );
      Object? err;
      await IOOverrides.runWithIOOverrides(() async {
        try {
          await rig.transfer.wipe();
        } catch (e) {
          err = e;
        }
      }, overrides);
      expect(_Overrides.deleteHits, greaterThanOrEqualTo(1));
      expect(err, isA<Failure>());
    });

    test('W2 wipe reports a root that cannot be found', () async {
      final transfer = SupabaseAdminFileTransfer(
        FakeSupabase(rig.events),
        root: () async => throw const FileSystemException('no root'),
        clock: () => DateTime.fromMillisecondsSinceEpoch(1000000000000),
        httpClient: () => MockClient((_) async => http.Response('', 200)),
      );
      Object? err;
      try {
        await transfer.wipe();
      } catch (e) {
        err = e;
      }
      expect(err, isA<Failure>());
    });

    test('W3 wipe control: removes the folder', () async {
      await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      await rig.transfer.wipe();
      expect(Directory('${rig.tmp.path}/admin_files').existsSync(), isFalse);
    });
  });

  group('deleteObject', () {
    test('O1 deleteObject reports a refused server delete', () async {
      final sb = _ThrowingSupabase(rig.events);
      final transfer = SupabaseAdminFileTransfer(
        sb,
        root: () async => rig.tmp,
        clock: () => DateTime.fromMillisecondsSinceEpoch(1000000000000),
        httpClient: () => MockClient((_) async => http.Response('', 200)),
      );
      final ptr = rig.pointer();
      Object? err;
      try {
        await transfer.deleteObject(ptr.path);
      } catch (e) {
        err = e;
      }
      expect(
        sb.storageClient.bucket.hits,
        1,
        reason: 'the refused remove was reached',
      );
      expect(
        err,
        isA<Failure>(),
        reason: 'a refused server delete must reach the caller',
      );
    });

    test('O2 deleteObject control', () async {
      final ptr = rig.pointer();
      await rig.transfer.deleteObject(ptr.path);
      expect(rig.events, contains('remove:${ptr.path}'));
    });
  });
}
