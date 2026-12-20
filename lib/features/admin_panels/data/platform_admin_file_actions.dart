import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../domain/admin_file_actions.dart';

/// [AdminFileActions] that reads, shares and saves admin files on the phone.
final class PlatformAdminFileActions implements AdminFileActions {
  /// Creates the actions; [channel] defaults to the `sis/downloads` channel.
  PlatformAdminFileActions({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('sis/downloads');

  final MethodChannel _channel;

  @override
  /// Returns the whole file as text, or null when it is missing, too large, binary or not UTF-8.
  Future<String?> readText(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      if (await file.length() > maxTextBytes) return null;
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes);
      if (text.contains('\u0000')) return null;
      return text;
    } catch (e) {
      log(
        'Reading an admin file failed: ${e.runtimeType}',
        name: 'sis.admin.files',
      );
      return null;
    }
  }

  @override
  /// Opens the phone's share sheet with the file; returns false if it could not start.
  Future<bool> share(String path) async {
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
      return true;
    } catch (e) {
      log(
        'Sharing an admin file failed: ${e.runtimeType}',
        name: 'sis.admin.files',
      );
      return false;
    }
  }

  @override
  /// Copies the file into the Downloads folder as [name]; returns false on any failure.
  Future<bool> saveToDownloads(String path, String name) async {
    try {
      final ok = await _channel.invokeMethod<bool>('save', {
        'path': path,
        'name': name,
      });
      return ok == true;
    } catch (e) {
      log(
        'Saving an admin file to Downloads failed: ${e.runtimeType}',
        name: 'sis.admin.files',
      );
      return false;
    }
  }
}
