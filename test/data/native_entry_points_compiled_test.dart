// This test verifies that Android native code correctly names background
// Flutter engines by specifying a Dart library and a function.  If a library
// is not reachable from lib/main.dart it will not be compiled into the
// released app, causing the engine to fail to find the function and show
// only generic words.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String code(String source) {
  return source
      .split('\n')
      .map((line) => line.trim().startsWith('//') ? '' : line)
      .join('\n');
}

Set<String> compiled(String root, Map<String, String> files) {
  final seen = <String>{};
  final queue = <String>[];
  queue.add(root);
  while (queue.isNotEmpty) {
    final path = queue.removeAt(0);
    if (!seen.add(path)) continue;
    final src = files[path] ?? '';
    final cleaned = code(src);
    final directiveReg = RegExp(
      r'''^\s*(?:import|export|part)\s+([^;]+);''',
      multiLine: true,
    );
    for (final match in directiveReg.allMatches(cleaned)) {
      final directive = match.group(1)!;
      if (directive.trim().startsWith('of')) continue; // part of
      final uriReg = RegExp(r'''['"]([^'"]+\.dart)['"]''');
      for (final uriMatch in uriReg.allMatches(directive)) {
        var uri = uriMatch.group(1)!;
        if (uri.startsWith('dart:') ||
            uri.startsWith('package:') && !uri.startsWith('package:sis/')) {
          continue;
        }
        if (uri.startsWith('package:sis/')) {
          uri = 'lib/${uri.substring('package:sis/'.length)}';
        } else {
          uri = Uri.parse(path).resolve(uri).path;
        }
        if (files.containsKey(uri)) queue.add(uri);
      }
    }
  }
  return seen;
}

void main() {
  final files = <String, String>{};
  for (final file in Directory(
    'lib',
  ).listSync(recursive: true).where((f) => f.path.endsWith('.dart'))) {
    final path = file.path.replaceAll('\\', '/');
    files[path] = File(path).readAsStringSync();
  }

  final native = <String>{};
  for (final file in Directory(
    'android/app/src/main/kotlin',
  ).listSync(recursive: true).where((f) => f.path.endsWith('.kt'))) {
    final content = File(file.path).readAsStringSync();
    final reg = RegExp(r'"package:sis/([^"]+\.dart)"');
    for (final m in reg.allMatches(content)) {
      native.add('lib/${m.group(1)}');
    }
  }

  test('the native code names background libraries', () {
    expect(native.length, greaterThanOrEqualTo(2));
    expect(
      native,
      contains('lib/features/notifications/data/push_peek_entry.dart'),
    );
    expect(
      native,
      contains('lib/features/admin_panels/data/admin_note_peek_entry.dart'),
    );
  });

  test(
    'every Dart library the native code starts is compiled into the app',
    () {
      final missing =
          native.difference(compiled('lib/main.dart', files)).toList()..sort();
      expect(
        missing,
        isEmpty,
        reason: 'not reached from lib/main.dart, so the released app has no such function',
      );
    },
  );

  test('the walk follows package, relative, export, part and conditional uris (self-check)', () {
    final fake = <String, String>{
      'lib/main.dart': '''
import 'package:sis/a.dart';
import 'b.dart' if (dart.library.io) 'c.dart';
''',
      'lib/a.dart': '''
export 'src/d.dart';
''',
      'lib/b.dart': '''
// nothing
''',
      'lib/c.dart': '''
// nothing
''',
      'lib/src/d.dart': '''
part 'e.dart';
// import 'package:sis/f.dart';
''',
      'lib/src/e.dart': '''
part of 'd.dart';
''',
      'lib/src/f.dart': '''
// not imported
''',
      'lib/f.dart': '''
// not imported
''',
      'lib/g.dart': '''
// not imported
''',
    };
    final result = compiled('lib/main.dart', fake);
    final expected = {
      'lib/main.dart',
      'lib/a.dart',
      'lib/b.dart',
      'lib/c.dart',
      'lib/src/d.dart',
      'lib/src/e.dart',
    };
    expect(result, equals(expected));
  });
}
