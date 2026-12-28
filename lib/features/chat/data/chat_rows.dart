import '../../../core/failure.dart';

/// Of [rows], those the server labelled with [chat]. An answer is not trusted to
/// be what was asked (CWE-345): a row of another chat would be judged by that
/// chat's privacy.
List<Map<String, dynamic>> rowsOfChat(
  String chat,
  Iterable<Map<String, dynamic>> rows,
) => [
  for (final r in rows)
    if (r['conversation_id'] == chat) r,
];

/// The failure for the answer to a send or an edit made in [chat] when the row
/// does not name [chat] (CWE-345), else null. Retryable, so a send keeps
/// waiting and is asked for again by its id.
Failure? foreignAnswer(String chat, Map<String, dynamic> row) {
  if (rowsOfChat(chat, [row]).isNotEmpty) {
    return null;
  }
  return NetworkFailure.localized(
    (s) => s.failServer,
    retryable: true,
    busy: ServerBusy.fault,
  );
}
