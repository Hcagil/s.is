import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/crypto/rust/api/admin_file_crypto.dart';
import '../domain/device_tries.dart';

/// Temporary phone tries. Only random test bytes are stored.
final class PhoneDeviceTries implements DeviceTries {
  PhoneDeviceTries(this._client);

  final SupabaseClient _client;

  static const _channel = MethodChannel('sis/device_facts');

  static const _syncedStore = FlutterSecureStorage(
    iOptions: IOSOptions(
      synchronizable: true,
      accessibility: KeychainAccessibility.first_unlock,
    ),
  );

  static const _keptStore = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  FlutterSecureStorage _store(TestItem item) =>
      item == TestItem.synced ? _syncedStore : _keptStore;

  String _name(TestItem item) => 'sis.devicecheck.${item.name}';

  bool _isNotHere(TestItem item) => item == TestItem.synced && !Platform.isIOS;

  static const _notHere = TryResult(
    TryState.notHere,
    'Only an iPhone has the synced key safe.',
  );

  TryResult _failed(Object e) {
    final text = e is PlatformException ? '${e.code} ${e.message}' : '$e';
    final reason = 'Error: $text';
    return TryResult(
      TryState.doesNot,
      reason.length > 200 ? reason.substring(0, 200) : reason,
    );
  }

  /// The parts of a test item, or null when the value is not one.
  (DateTime, String)? _parse(String value) {
    final parts = value.split('|');
    if (parts.length != 3 || parts[0] != 'TEST') return null;
    final written = DateTime.tryParse(parts[1]);
    if (written == null || parts[2].length < 6) return null;
    return (written, parts[2].substring(0, 6));
  }

  List<int> _random(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  String _local(DateTime time) {
    final t = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  String _secs(Stopwatch watch) =>
      (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);

  Future<String> _heat() async {
    try {
      return await _channel.invokeMethod<String>('heat') ?? 'not known';
    } catch (_) {
      return 'not known';
    }
  }

  @override
  Future<bool> allowed() async {
    try {
      return await _client.rpc('device_check_allowed') == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> phoneFacts() async {
    final lines = <String>[];
    try {
      if (Platform.isAndroid) {
        final facts = await _channel.invokeMapMethod<String, String>('facts');
        lines.add(
          'Phone: ${facts?['model'] ?? 'unknown'}, '
          'Android ${facts?['os'] ?? 'unknown'}',
        );
      } else {
        lines.add(
          'Phone: ${Platform.operatingSystem} '
          '${Platform.operatingSystemVersion}',
        );
      }
    } catch (_) {
      lines.add('Phone: unknown');
    }
    try {
      final locked = await LocalAuthentication().isDeviceSupported();
      lines.add('Screen lock: ${locked ? 'yes' : 'no'}');
    } catch (_) {
      lines.add('Screen lock: unknown');
    }
    try {
      final info = await PackageInfo.fromPlatform();
      lines.add('SIS: ${info.version} (${info.buildNumber})');
    } catch (_) {
      lines.add('SIS: unknown');
    }
    return lines.join('\n');
  }

  @override
  Future<void> removeOld() async {
    for (final item in TestItem.values) {
      if (_isNotHere(item)) continue;
      try {
        final value = await _store(item).read(key: _name(item));
        final parsed = value == null ? null : _parse(value);
        if (parsed == null) continue;
        if (DateTime.now().difference(parsed.$1) > const Duration(days: 7)) {
          await _store(item).delete(key: _name(item));
        }
      } catch (_) {}
    }
    // Left over only when the app was killed during a speed test.
    try {
      await for (final entity in Directory.systemTemp.list()) {
        final name = entity.path.split(Platform.pathSeparator).last;
        if (entity is Directory && name.startsWith('sis_devicecheck')) {
          await entity.delete(recursive: true);
        }
      }
    } catch (_) {}
  }

  @override
  Future<TryResult> write(TestItem item) async {
    if (_isNotHere(item)) return _notHere;
    try {
      final mark = base64Encode(_random(32));
      final value = 'TEST|${DateTime.now().toUtc().toIso8601String()}|$mark';
      await _store(item).write(key: _name(item), value: value);
      final back = await _store(item).read(key: _name(item));
      return back == value
          ? TryResult(
              TryState.works,
              'Written and read back. Mark ${mark.substring(0, 6)}.',
            )
          : const TryResult(
              TryState.doesNot,
              'Written, but reading it back gave something else.',
            );
    } catch (e) {
      return _failed(e);
    }
  }

  @override
  Future<TryResult> read(TestItem item) async {
    if (_isNotHere(item)) return _notHere;
    try {
      final value = await _store(item).read(key: _name(item));
      if (value == null) {
        return const TryResult(TryState.doesNot, 'No test item found.');
      }
      final parsed = _parse(value);
      if (parsed == null) {
        return const TryResult(
          TryState.doesNot,
          'Found something that is not a test item.',
        );
      }
      return TryResult(
        TryState.works,
        'Found. Written ${_local(parsed.$1)}, mark ${parsed.$2}.',
      );
    } catch (e) {
      return _failed(e);
    }
  }

  @override
  Future<TryResult> delete(TestItem item) async {
    if (_isNotHere(item)) return _notHere;
    try {
      await _store(item).delete(key: _name(item));
      final after = await _store(item).read(key: _name(item));
      return after == null
          ? const TryResult(TryState.works, 'Deleted.')
          : const TryResult(TryState.doesNot, 'Still there after delete.');
    } catch (e) {
      return _failed(e);
    }
  }

  @override
  Future<TryResult> speed(int megabytes, bool Function() stopped) async {
    const pieceMb = 5;
    const pieceBytes = pieceMb * 1024 * 1024;
    Directory? dir;
    try {
      final key = _random(32);
      dir = await Directory.systemTemp.createTemp('sis_devicecheck');
      final plainPath = '${dir.path}/plain.bin';
      final sealedPath = '${dir.path}/sealed.bin';
      final openedPath = '${dir.path}/opened.bin';
      await File(plainPath).writeAsBytes(_random(pieceBytes));

      final lock = Stopwatch();
      final unlock = Stopwatch();
      var peak = 0;
      for (var done = 0; done < megabytes ~/ pieceMb; done++) {
        if (stopped()) {
          return TryResult(
            TryState.doesNot,
            'Stopped after ${done * pieceMb} MB.',
          );
        }
        lock.start();
        final sealed = await adminFileEncrypt(
          srcPath: plainPath,
          dstPath: sealedPath,
          key: key,
          dir: 1,
        );
        lock.stop();
        unlock.start();
        final length = await adminFileDecrypt(
          srcPath: sealedPath,
          dstPath: openedPath,
          key: key,
          dir: 1,
          csize: sealed.csize,
          digest: sealed.digest,
        );
        unlock.stop();
        peak = max(peak, ProcessInfo.currentRss);
        if (length != BigInt.from(pieceBytes)) {
          return const TryResult(
            TryState.doesNot,
            'Unlocked data had the wrong size.',
          );
        }
      }
      return TryResult(
        TryState.works,
        '$megabytes MB: lock ${_secs(lock)} s, unlock ${_secs(unlock)} s. '
        'Memory peak ${peak ~/ (1024 * 1024)} MB. Heat: ${await _heat()}.',
      );
    } catch (e) {
      return _failed(e);
    } finally {
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
    }
  }
}
