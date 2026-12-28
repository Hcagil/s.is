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
