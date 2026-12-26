import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Future<({int code, String out, String calls})> check(
  Map<String, String> files, {
  bool kill = false,
  bool actions = false,
}) async {
  final tmp = Directory.systemTemp.createTempSync('oldapp');
  addTearDown(() => tmp.deleteSync(recursive: true));
  final repo = '${tmp.path}/r';

  // Helper to write files with parents
  void write(String path, String content) {
    final file = File('$repo/$path');
    file.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  // Base files
  write('pubspec.yaml', '''
name: fx
publish_to: none
environment:
  sdk: ^3.0.0
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
  write('dart_test.yaml', '''
tags:
  integration:
''');
  write('supabase/.keep', '');
  files.forEach(write);

  // Copy the script
  final scriptSrc = File('tool/old_app_check.sh');
  final scriptDst = File('$repo/tool/old_app_check.sh');
  scriptDst.createSync(recursive: true);
  scriptDst.writeAsStringSync(scriptSrc.readAsStringSync());

  // the fixture is a git repo with one release tag and one later commit
  final git = await Process.run('bash', [
    '-ec',
    'git init -q; git config user.email a@mail.test; git config user.name a; git config commit.gpgsign false; '
        'git add -A; git commit -qm c; git tag v1.0.101+101; echo x > x; git add -A; git commit -qm last',
  ], workingDirectory: repo);
  expect(git.exitCode, 0, reason: '${git.stderr}');

  // Compose script
  final composePath = '${tmp.path}/compose.sh';
  final composeContent = r'''#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in *"supabase status"*) echo 'SECRET_KEY="k"'; exit 0 ;; esac
dir=
for a in "$@"; do case "$a" in *:/workspace) dir=${a%:/workspace} ;; esac; done
cd "$dir"
while [ "$1 $2" != "flutter pub" ] && [ "$1 $2" != "flutter test" ]; do shift; done
shift
if [ "$1" = pub ]; then exec flutter pub get --offline; fi
if [ -z "${KILL:-}" ]; then exec flutter "$@"; fi
setsid flutter "$@" &
pid=$!
for i in $(seq 600); do [ -f "$MARK" ] && break; sleep 0.5; done
[ -f "$MARK" ] || exit 99
kill -9 -- -$pid
wait $pid
''';
  File(composePath)
    ..createSync(recursive: true)
    ..writeAsStringSync(composeContent);
  Process.runSync('chmod', ['+x', composePath]);

  // Run the check script
  final r = await Process.run(
    'bash',
    ['tool/old_app_check.sh'],
    workingDirectory: repo,
    environment: {
      'OLD_APP_MIN': '1',
      'OLD_APP_COMPOSE': composePath,
      'OLD_APP_RESET_CMD': 'true',
      'CALLS': '${tmp.path}/calls',
      'MARK': '${tmp.path}/mark',
      if (kill) 'KILL': '1',
      if (actions) 'GITHUB_ACTIONS': 'true',
    },
  );

  final calls = File('${tmp.path}/calls').existsSync()
      ? File('${tmp.path}/calls').readAsStringSync()
      : '';
  return (code: r.exitCode, out: '${r.stdout}${r.stderr}', calls: calls);
}

String dartTest(String body) =>
    '''
@Tags(['integration'])
library;

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  $body
}
''';

void main() {
  test('a passing test is PASS', () async {
    final r = await check({
      'test/integration/a_test.dart': dartTest('test(\'a\', () {});'),
    });
    expect(r.code, 0);
    expect(r.out, contains('PASS v1.0.101+101'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a failing test is FAIL', () async {
    final r = await check({
      'test/integration/a_test.dart': dartTest('''
test('a', () {});
test('b', () => expect(1, 2));
'''),
    });
    expect(r.code, 1);
    expect(r.out, contains('FAIL v1.0.101+101'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a failing test is FAIL under GITHUB_ACTIONS too', () async {
    final r = await check({
      'test/integration/a_test.dart': dartTest('''
test('a', () {});
test('b', () => expect(1, 2));
'''),
    }, actions: true);
    expect(r.code, 1, reason: r.out);
    expect(r.out, contains('FAIL v1.0.101+101'));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('all tests skipped is ERROR', () async {
    final r = await check({
      'test/integration/a_test.dart': dartTest('''
test('a', () => markTestSkipped('no'));
'''),
    });
    expect(r.code, 1);
    expect(r.out, contains('ERROR v1.0.101+101'));
    expect(r.out, contains('All tests skipped.'));
    expect(r.out, isNot(contains('PASS v1.0.101+101')));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
    'a folder with no tests is UNCHECKED and the runner is not started',
    () async {
      final r = await check({'test/integration/.keep': ''});
      expect(r.code, 0);
      expect(r.out, contains('UNCHECKED'));
      expect(r.calls, isNot(contains('flutter test')));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a runner killed halfway is ERROR, not FAIL', () async {
    final r = await check({
      'test/integration/a_test.dart': dartTest('''
test('a', () {});
test('b', () async {
  File(Platform.environment['MARK']!).writeAsStringSync('x');
  await Future<void>.delayed(const Duration(minutes: 4));
});
'''),
    }, kill: true);
    expect(r.code, 1);
    expect(r.out, contains('ERROR v1.0.101+101'));
    expect(r.out, isNot(contains('FAIL v1.0.101+101')));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
