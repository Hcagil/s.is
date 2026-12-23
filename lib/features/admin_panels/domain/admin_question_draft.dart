import 'dart:convert';

import 'admin_models.dart';

/// An unsent answer belongs to exactly this question and these options.
String adminQuestionFingerprint(AdminQuestion q) =>
    jsonEncode([q.kind, q.text, q.answers]);

/// What an unsent answer is besides its typed text: the chosen option, whether
/// Save was tapped, and the question it was made for.
final class AdminQuestionChoice {
  const AdminQuestionChoice({
    required this.fingerprint,
    this.sel,
    this.saved = false,
  });

  /// [adminQuestionFingerprint] of the question the owner saw.
  final String fingerprint;

  /// The chosen option's place among that question's options.
  final int? sel;

  /// The written answer was saved (ready to send).
  final bool saved;

  String encode() => jsonEncode({'f': fingerprint, 's': sel, 'k': saved});

  /// Null when [raw] is not a stored choice; never throws.
  static AdminQuestionChoice? tryParse(String raw) {
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! Map) return null;
      final f = parsed['f'];
      if (f is! String) return null;
      final s = parsed['s'];
      return AdminQuestionChoice(
        fingerprint: f,
        sel: s is int ? s : null,
        saved: parsed['k'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}
