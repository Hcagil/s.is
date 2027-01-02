import 'dart:convert';

import 'admin_question_draft.dart';

/// A sent message not yet confirmed is stored under this prefix.
const adminOutPrefix = 'out:';

/// How long a sent message not yet confirmed is kept.
const adminOutKeep = Duration(days: 29);

/// How many sent messages not yet confirmed are kept.
const adminOutMax = 50;

/// One send kept on the phone until it is confirmed.
final class AdminOutRecord {
  const AdminOutRecord(this.sent, {this.code, this.refusal});

  /// upSeq 0 = the server has not taken it: it waits.
  final AdminSentMark sent;

  /// Why the computer refused it, else null.
  final String? code;

  /// [AdminRefusal] by name when the server refused it, else null.
  final String? refusal;

  String get answerId => sent.message['answer_id'] as String? ?? '';

  String encode() => jsonEncode({
    'e': sent.epoch,
    'u': sent.upSeq,
    't': sent.at,
    'm': sent.message,
    'c': ?code,
    'r': ?refusal,
  });

  /// Null when [raw] is not a stored record; never throws.
  static AdminOutRecord? tryParse(String raw) {
    try {
      final parsed = jsonDecode(raw) as Map<String, Object?>;
      final e = parsed['e'];
      final u = parsed['u'];
      final t = parsed['t'];
      final m = parsed['m'];
      if (e is! int || u is! int || t is! int || m is! Map<String, Object?>) {
        return null;
      }
      final code = parsed['c'];
      final refusal = parsed['r'];
      return AdminOutRecord(
        (epoch: e, upSeq: u, at: t, message: Map<String, Object?>.from(m)),
        code: code is String ? code : null,
        refusal: refusal is String ? refusal : null,
      );
    } catch (_) {
      return null;
    }
  }
}
