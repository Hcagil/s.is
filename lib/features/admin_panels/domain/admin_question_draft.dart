import 'dart:convert';

import 'admin_models.dart';

/// An unsent answer belongs to exactly this question and these options.
String adminQuestionFingerprint(AdminQuestion q) =>
    jsonEncode([q.kind, q.text, q.answers]);

/// The up row of an answer on its way, when it was sent (ms since epoch) and
/// the message, kept for Send again.
typedef AdminSentMark = ({
  int epoch,
  int upSeq,
  int at,
  Map<String, Object?> message,
});

/// What an unsent answer is besides its typed text: the chosen option, whether
/// Save was tapped, and the question it was made for.
final class AdminQuestionChoice {
  const AdminQuestionChoice({
    required this.fingerprint,
    this.sel,
    this.saved = false,
    this.sent,
  });

  /// [adminQuestionFingerprint] of the question the owner saw.
  final String fingerprint;

  /// The chosen option's place among that question's options.
  final int? sel;

  /// The written answer was saved (ready to send).
  final bool saved;

  /// Set while the answer is on its way.
  final AdminSentMark? sent;

  AdminQuestionChoice withSent(AdminSentMark? mark) => AdminQuestionChoice(
    fingerprint: fingerprint,
    sel: sel,
    saved: saved,
    sent: mark,
  );

  String encode() => jsonEncode({
    'f': fingerprint,
    's': sel,
    'k': saved,
    if (sent != null) ...{
      'e': sent!.epoch,
      'u': sent!.upSeq,
      't': sent!.at,
      'm': sent!.message,
    },
  });

  /// Null when [raw] is not a stored choice; never throws.
  static AdminQuestionChoice? tryParse(String raw) {
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map) return null;
      final f = parsed['f'];
      if (f is! String) return null;
      final s = parsed['s'];
      final e = parsed['e'];
      final u = parsed['u'];
      final t = parsed['t'];
      final m = parsed['m'];
      return AdminQuestionChoice(
        fingerprint: f,
        sel: s is int ? s : null,
        saved: parsed['k'] == true,
        sent: e is int && u is int && t is int && m is Map
            ? (epoch: e, upSeq: u, at: t, message: Map<String, Object?>.from(m))
            : null,
      );
    } catch (_) {
      return null;
    }
  }
}
