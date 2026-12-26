String shownId(String text) => text.replaceAllMapped(
  RegExp(r'\b(?:Mock|[QTR])-[A-Z](?:-[a-z]+)?-\d+'),
  (m) => m[0]!.replaceAll('-', '\u2011'),
);

String plainId(String text) => text.replaceAll('\u2011', '-');

String toCheck(int n) => 'To check $n';
