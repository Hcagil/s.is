import 'dart:convert';
import 'dart:ui';

import 'package:flutter/widgets.dart';

import '../../../data/crypto/rust/api/admin_view_crypto.dart';
import '../../../data/crypto/rust/frb_generated.dart';
import '../../notifications/data/push_peek_entry.dart' show peekChannel;
import 'admin_key_store.dart';

/// Note kinds the peek entry is allowed to show.
const adminNoteKinds = {'status'};

/// Result of opening one sealed admin note.
typedef AdminNoteOpened = ({
  String? line,
  String? kind,
  String? conv,
  String? reason,
});

/// Opens one sealed admin note in memory and returns the line, or a fixed failure reason.
AdminNoteOpened openAdminNote({
  required AdminKeys? keys,
  required int epoch,
  required int n,
  required String? ct,
  required int nowSec,
}) {
  AdminNoteOpened fail(String reason) =>
      (line: null, kind: null, conv: null, reason: reason);

  if (keys == null) return fail('no_keys');
  final pinned = keys.pinned;
  if (pinned == null) return fail('not_pinned');
  if (ct == null || ct.isEmpty) return fail('no_ct');
  final floor = keys.pinnedEpoch > keys.downEpoch
      ? keys.pinnedEpoch
      : keys.downEpoch;
  if (epoch < floor) return fail('old_epoch');

  final List<int> wire;
  try {
    wire = base64Decode(ct);
  } on FormatException {
    return fail('bad_ct');
  }

  final List<int> plain;
  try {
    plain = adminViewOpen(
      mySecret: keys.secret,
      peerPublic: pinned,
      dir: 2,
      epoch: epoch,
      seq: BigInt.from(n),
      wire: wire,
    );
  } catch (_) {
    return fail('no_open');
  }

  final Object? obj;
  try {
    obj = jsonDecode(utf8.decode(plain));
  } catch (_) {
    return fail('bad_json');
  }
  if (obj is! Map || obj['v'] != 1) return fail('bad_json');

  final k = obj['k'];
  if (k is! String || !adminNoteKinds.contains(k)) return fail('unknown_kind');

  final t = obj['t'];
  if (t is! int || nowSec - t > 86400 || t - nowSec > 600) {
    return fail('bad_time');
  }

  final l = obj['l'];
  if (l is! String || l.isEmpty) return fail('bad_json');

  final c = obj['c'];
  final conv = (c is String && RegExp(r'^c-[0-9]{1,9}$').hasMatch(c))
      ? c
      : null;

  return (line: l, kind: k, conv: conv, reason: null);
}

/// Headless entry point: opens one admin note and reports the result to Android.
@pragma('vm:entry-point')
Future<void> adminNotePeekMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();

  String? line;
  String? kind;
  String? conv;
  String? reason;
  try {
    final a = await peekChannel.invokeMapMethod<String, String>('take');
    final e = int.tryParse(a?['e'] ?? '');
    final n = int.tryParse(a?['n'] ?? '');
    if (e == null || n == null) {
      reason = 'no_args';
    } else {
      var ready = true;
      try {
        await RustLib.init();
      } catch (err) {
        ready = false;
        reason = 'other:${err.runtimeType}';
      }
      if (ready) {
        final keys = await AdminKeyStore().load();
        final r = openAdminNote(
          keys: keys,
          epoch: e,
          n: n,
          ct: a?['ct'],
          nowSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        );
        line = r.line;
        kind = r.kind;
        conv = r.conv;
        reason = r.reason;
      }
    }
  } catch (err) {
    line = null;
    kind = null;
    conv = null;
    reason = 'other:${err.runtimeType}';
  }

  await peekChannel.invokeMethod<void>('done', {
    'line': line,
    'kind': kind,
    'conv': conv,
    'reason': reason,
  });
}
