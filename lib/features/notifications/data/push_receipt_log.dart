import 'dart:convert';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A small on-phone ring buffer of push receipts (what became of each push),
/// newest last, at most [_max]. Runs in the app AND in the FCM background
/// isolate, so every read reloads shared preferences first.
///
/// It exists because the background isolate has no Supabase session (two
/// isolates refreshing one rotating refresh token could sign the member out):
/// the app uploads the receipts on its next open. Never holds message text.
final class PushReceiptLog {
  PushReceiptLog._();

  static const _prefsKey = 'sis.push_receipts';
  static const _max = 50;
  static const _adminArrival = 'sis.push_arrival.admin:';
  static int? _build;
  static Future<void> _lock = Future.value();

  /// Appends run one at a time in this isolate, so concurrent handlers (a Doze
  /// backlog) never overwrite each other's entry. Only [add] takes it: the
  /// other writers run in the app, never concurrently with themselves.
  static Future<void> _locked(Future<void> Function() f) {
    final run = _lock.then((_) => f());
    _lock = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// Never throws: a receipt must not be able to break what it reports on.
  /// [note] is a short measurement text (timings, never message content),
  /// stored in the receipt's existing text column when there is no error.
  static Future<void> add(
    String stage, {
    String? messageId,
    Object? error,
    String? label,
    String? note,
  }) => _locked(() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final entries = [...?prefs.getStringList(_prefsKey)];
      if (entries.length >= _max) {
        entries.removeRange(0, entries.length - _max + 1);
      }
      final build = await _buildNumber();
      entries.add(
        jsonEncode({
          'stage': stage,
          'message_id': ?messageId,
          'error': ?(note ?? (error == null ? null : _errorText(error, label))),
          'build': ?build,
          'occurred_at': DateTime.now().toUtc().toIso8601String(),
        }),
      );
      await prefs.setStringList(_prefsKey, entries);
    } catch (_) {}
  });

  /// Turns each admin push whose line could not be opened (PushArrivalReceiver.kt
  /// left `peek=<code>` in its arrival note) into one receipt, read at upload:
  /// the draw can end after the background handler ran. Never throws.
  static Future<void> addAdminReasons() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      for (final key in prefs.getKeys().toList()) {
        if (!key.startsWith(_adminArrival)) continue;
        if (!(prefs.getString(key) ?? '').contains(',n,peek=')) continue;
        final arrival = await takeArrival(
          key.substring('sis.push_arrival.'.length),
        );
        if (arrival != null) await add('error', note: 'admin_note $arrival');
      }
    } catch (_) {}
  }

  static Future<List<Map<String, Object?>>> pending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final out = <Map<String, Object?>>[];
      for (final s in prefs.getStringList(_prefsKey) ?? const <String>[]) {
        try {
          out.add((jsonDecode(s) as Map).cast<String, Object?>());
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Drops the [count] oldest receipts (the ones just uploaded).
  static Future<void> removeFirst(int count) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final entries = [...?prefs.getStringList(_prefsKey)];
      await prefs.setStringList(
        _prefsKey,
        entries.length <= count ? [] : entries.sublist(count),
      );
    } catch (_) {}
  }

  /// Removes exactly what was uploaded, so receipts the background isolate
  /// appended meanwhile (or that a full ring rotated) are never deleted by
  /// count.
  static Future<void> removeUploaded(
    List<Map<String, Object?>> uploaded,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final sent = {for (final m in uploaded) jsonEncode(m)};
      final rest = [
        for (final e in prefs.getStringList(_prefsKey) ?? const <String>[])
          if (!sent.contains(e)) e,
      ];
      await prefs.setStringList(_prefsKey, rest);
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await prefs.remove(_prefsKey);
      // The next member must not send the last one's codes.
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith(_adminArrival)) await prefs.remove(key);
      }
    } catch (_) {}
  }

  static Future<int?> _buildNumber() async {
    if (_build != null) return _build;
    try {
      return _build = int.tryParse(
        (await PackageInfo.fromPlatform()).buildNumber,
      );
    } catch (_) {
      return null;
    }
  }

  /// The exception's runtime type only, never its text: it can quote a push
  /// or a device path, and a receipt leaves the phone.
  static String _errorText(Object e, String? label) =>
      label == null ? '${e.runtimeType}' : '$label: ${e.runtimeType}';

  static final _priorityWord = RegExp(r'^[a-z?]{1,10}$');
  // Optional 5th field of a drawn push's note: the peek reason code (PeekRunner.kt), `...,n,peek=<code>`.
  static final _peekCode = RegExp(r'^peek=[a-z_]{1,24}(:[A-Za-z0-9_]{1,40})?$');

  /// What the Android side noted when [messageId]'s push reached the phone
  /// (PushArrivalReceiver.kt), as `native=ms prio=delivered/original`, plus
  /// ` fast=native` when that side already drew the push itself
  /// (InstantPush.kt; also while a paced draw is still queued), or null when nothing was noted (iPhone, an older build, or already
  /// taken). Removes the note. Never throws.
  static Future<String?> takeArrival(String? messageId) async {
    if (messageId == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final key = 'sis.push_arrival.$messageId';
      final raw = prefs.getString(key);
      if (raw == null) return null;
      await prefs.remove(key);
      final p = raw.split(',');
      final ms = int.tryParse(p[0]);
      // 'n': the native receiver drew the push; 'q': it queued the push to be drawn (paced) and has not finished yet.
      final peek = p.length == 5 && p[3] == 'n' && _peekCode.hasMatch(p[4]);
      final fast = (p.length == 4 && (p[3] == 'n' || p[3] == 'q')) || peek;
      if ((p.length != 3 && !fast) ||
          ms == null ||
          ms <= 0 ||
          !_priorityWord.hasMatch(p[1]) ||
          !_priorityWord.hasMatch(p[2])) {
        return null;
      }
      return 'native=$ms prio=${p[1]}/${p[2]}${fast ? ' fast=native' : ''}${peek ? ' ${p[4]}' : ''}';
    } catch (_) {
      return null;
    }
  }
}
