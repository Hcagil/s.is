/// Whether an answer option asks the owner to write something: its text,
/// ignoring case, contains "(write" (like "Change something (write what)") or
/// starts with "write" (like "Write it in the answer box"). Such an option opens
/// the same write box as Other; the answer sent is `<option>: <typed text>`.
bool adminAnswerAsksToWrite(String answer) {
  final a = answer.trim().toLowerCase();
  return a.contains('(write') || a.startsWith('write');
}
