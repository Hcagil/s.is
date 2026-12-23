import 'dart:async';

import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

class FakeAdminFileTransfer implements AdminFileTransfer {
  Result<AdminFilePointer>? uploadResult;
  Result<String> receiveResult = const Ok('/tmp/in/file.bin');
  Completer<Result<String>>? receiveHold;
  Completer<Result<AdminFilePointer>>? uploadHold;

  /// When set, [keepSent] waits for it, like a slow copy of a big file.
  Completer<void>? keepSentHold;

  final List<
    ({String srcPath, String name, String mime, String? conv, String? text})
  >
  uploads = [];

  final List<({AdminFilePointer p, String? bridgeUid})> receives = [];

  final List<String> deletedObjects = [];
  final List<String> deletedFiles = [];
  int wipes = 0;
  final List<String> kept = [];

  /// Null: succeed with a path under admin_files/sent named like the source.
  Result<String>? keepSentResult;

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    uploads.add((
      srcPath: srcPath,
      name: name,
      mime: mime,
      conv: conv,
      text: text,
    ));
    if (uploadHold != null) {
      return uploadHold!.future;
    }
    return uploadResult ?? const Err(NetworkFailure('x'));
  }

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    receives.add((p: p, bridgeUid: bridgeUid));
    if (receiveHold != null) {
      return receiveHold!.future;
    }
    return receiveResult;
  }

  @override
  Future<void> deleteObject(String path) async {
    deletedObjects.add(path);
  }

  @override
  Future<void> deleteFile(String path) async {
    deletedFiles.add(path);
  }

  @override
  Future<Result<String>> keepSent(String srcPath) async {
    kept.add(srcPath);
    await keepSentHold?.future;
    return keepSentResult ??
        Ok('/tmp/admin_files/sent/${srcPath.split('/').last}');
  }

  @override
  Future<void> wipe() async {
    wipes += 1;
  }
}

/// 2026-12-17T12:00:00Z, the clock every file test uses.
const int testNowSeconds = 1797508800;

AdminFilePointer testPointer({
  AdminFileDir dir = AdminFileDir.down,
  String path =
      '11111111-2222-4333-8444-555555555555/0123456789abcdef0123456789abcdef',
  String key = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  int size = 100,
  int csize = 116,
  String digest =
      '0000000000000000000000000000000000000000000000000000000000000000',
  String name = 'a.txt',
  String mime = 'text/plain',
  int exp = testNowSeconds + 86400,
  String? conv,
  String? text,
}) {
  return AdminFilePointer(
    dir: dir,
    path: path,
    key: key,
    size: size,
    csize: csize,
    digest: digest,
    name: name,
    mime: mime,
    exp: exp,
    conv: conv,
    text: text,
  );
}
