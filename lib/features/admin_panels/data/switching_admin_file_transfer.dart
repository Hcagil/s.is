import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../domain/admin_file.dart';
import '../domain/admin_file_entry.dart';
import 'admin_tunnel.dart';
import 'supabase_admin_file_transfer.dart';

/// Tunnel first, cloud fallback; file path rule and uid unchanged.
final class SwitchingAdminFileTransfer
    implements AdminFileTransfer, AdminWipeAware {
  SwitchingAdminFileTransfer(this._cloud, this._tunnel, this._main);
  final AdminFileTransfer _cloud;
  final AdminDirectRail _tunnel;
  final SupabaseClient _main;

  SupabaseAdminFileTransfer? _directCache;
  SupabaseClient? _directFor;

  /// Counts wipes: a direct try that ends after one is not repeated on the cloud.
  int _wipes = 0;

  AdminFileTransfer? get _direct {
    final c = _tunnel.client;
    if (c == null) return null;
    if (!identical(_directFor, c)) {
      _directCache = SupabaseAdminFileTransfer(
        c,
        uid: () => _main.auth.currentUser?.id,
        token: () => _tunnel.endpoint?.token,
      );
      _directFor = c;
    }
    return _directCache;
  }

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    final d = _direct;
    if (d != null) {
      final wipes = _wipes;
      final r = await d.upload(
        srcPath: srcPath,
        name: name,
        mime: mime,
        conv: conv,
        text: text,
        onProgress: onProgress,
      );
      if (r is Ok<AdminFilePointer> || wipes != _wipes) return r;
      // The cloud try seals again (new key, new path); the direct object may stay behind.
    }
    return _cloud.upload(
      srcPath: srcPath,
      name: name,
      mime: mime,
      conv: conv,
      text: text,
      onProgress: onProgress,
    );
  }

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    final d = _direct;
    if (d != null) {
      final wipes = _wipes;
      final r = await d.receive(
        p,
        bridgeUid: bridgeUid,
        onProgress: onProgress,
      );
      if (r is Ok<String> || wipes != _wipes) return r;
    }
    return _cloud.receive(p, bridgeUid: bridgeUid, onProgress: onProgress);
  }

  @override
  Future<void> deleteObject(String path) async {
    final d = _direct;
    if (d != null) {
      try {
        await d.deleteObject(path);
      } catch (_) {}
    }
    await _cloud.deleteObject(path);
  }

  @override
  Future<void> deleteFile(String path) => _cloud.deleteFile(path);

  @override
  Future<Result<String>> keepSent(String srcPath) => _cloud.keepSent(srcPath);

  @override
  void beginWipe() {
    _wipes++;
    _directCache = null;
    _directFor = null;
  }

  @override
  Future<void> wipe() {
    beginWipe();
    return _cloud.wipe();
  }
}
