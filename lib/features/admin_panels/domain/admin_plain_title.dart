/// A title as plain words: paired markdown marks are removed, all else stays as typed.
String adminPlainTitle(String text) {
  // Code spans step aside first: their content stays as it is.
  final code = <String>[];
  // NUL marks the code spans below: one in the text itself would break the page.
  var out = text.replaceAll('\x00', '').replaceAllMapped(
    RegExp(r'`([^`\n]+)`'),
    (m) {
      code.add(m[1]!);
      return '\x00${code.length - 1}\x00';
    },
  );
  for (final pair in _pairs) {
    out = out.replaceAllMapped(pair, (m) => m[1]!);
  }
  return out.replaceAllMapped(
    RegExp('\x00([0-9]+)\x00'),
    (m) => code[int.parse(m[1]!)],
  );
}

// Bold before italic. The inner text starts and ends with a non-space; "_" also
// needs no letter or digit outside, so snake_case stays.
final _pairs = [
  RegExp(r'\*\*(?=\S)(.+?)(?<=\S)\*\*'),
  RegExp(
    r'(?<![\p{L}\p{N}_])__(?=\S)(.+?)(?<=\S)__(?![\p{L}\p{N}_])',
    unicode: true,
  ),
  RegExp(r'(?<!\*)\*(?![\s*])(.+?)(?<![\s*])\*(?!\*)'),
  RegExp(
    r'(?<![\p{L}\p{N}_])_(?=\S)(.+?)(?<=\S)_(?![\p{L}\p{N}_])',
    unicode: true,
  ),
];
