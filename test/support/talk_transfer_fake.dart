import 'dart:async';
import 'dart:io';

import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

import '../features/admin_panels/application/admin_file_fakes.dart';

/// One upload asked of the server, waiting for the test's answer.
class UploadAsk {
  final String srcPath;
  final String name;
  final String mime;
  final List<int>? bytes;
  final void Function(double fraction)? onProgress;
  final Completer<Result<AdminFilePointer>> answer =
      Completer<Result<AdminFilePointer>>();

  UploadAsk({
    required this.srcPath,
    required this.name,
    required this.mime,
    this.bytes,
    this.onProgress,
  });
}

/// Uploads the test can hold, fail or finish one by one; reads the real file like the real one.
class TalkTransfer extends FakeAdminFileTransfer {
  final List<UploadAsk> asks = <UploadAsk>[];
  bool hold = false;
  int failNext = 0;

  Result<AdminFilePointer> ok(UploadAsk a) => Ok(
    testPointer(dir: AdminFileDir.up, name: a.name, mime: a.mime, conv: 'c1'),
  );

  void finish(int i) => asks[i].answer.complete(ok(asks[i]));
  void fail(int i) => asks[i].answer.complete(const Err(NetworkFailure('x')));

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    final f = File(srcPath);
    final ask = UploadAsk(
      srcPath: srcPath,
      name: name,
      mime: mime,
      bytes: f.existsSync() ? f.readAsBytesSync() : null,
      onProgress: onProgress,
    );
    asks.add(ask);
    if (failNext > 0) {
      failNext--;
      ask.answer.complete(const Err(NetworkFailure('x')));
    } else if (!hold) {
      ask.answer.complete(ok(ask));
    }
    return ask.answer.future;
  }

  @override
  Future<Result<String>> keepSent(String srcPath) async {
    kept.add(srcPath);
    final f = File(srcPath);
    if (!f.existsSync()) return Ok(srcPath);
    // A copy beside the source, as the real one keeps its own.
    final cut = srcPath.lastIndexOf('/') + 1;
    final to = '${srcPath.substring(0, cut)}sent-${srcPath.substring(cut)}';
    f.copySync(to);
    return Ok(to);
  }

  @override
  Future<void> deleteFile(String path) async {
    deletedFiles.add(path);
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  }
}
