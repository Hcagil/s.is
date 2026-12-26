import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_plain_title.dart';

void main() {
  test('removes bold markdown **', () {
    expect(adminPlainTitle('a **bold** b'), 'a bold b');
  });

  test('removes bold markdown __', () {
    expect(adminPlainTitle('a __bold__ b'), 'a bold b');
  });

  test('removes italic markdown *', () {
    expect(adminPlainTitle('a *it* b'), 'a it b');
  });

  test('removes italic markdown _', () {
    expect(adminPlainTitle('a _it_ b'), 'a it b');
  });

  test('removes backticks around code', () {
    expect(adminPlainTitle('run `flutter test` now'), 'run flutter test now');
  });

  test('does not remove single * in arithmetic', () {
    expect(adminPlainTitle('3 * 4'), '3 * 4');
  });

  test('does not remove multiple * in arithmetic', () {
    expect(adminPlainTitle('2 * 3 * 4'), '2 * 3 * 4');
  });

  test('keeps snake_case words', () {
    expect(adminPlainTitle('use snake_case here'), 'use snake_case here');
  });

  test('keeps snake_case words in multiple words', () {
    expect(adminPlainTitle('a_b_c and x_y'), 'a_b_c and x_y');
  });

  test('does not remove * when not paired', () {
    expect(adminPlainTitle('note * one'), 'note * one');
  });

  test('keeps code content with markdown inside', () {
    expect(adminPlainTitle('code `a_b **c**` end'), 'code a_b **c** end');
  });

  test(
    'a title with NUL characters is stripped of them, then of the marks',
    () {
      expect(adminPlainTitle('a\x00 **bo\x00ld** `c\x00`\x00'), 'a bold c');
    },
  );

  test('returns plain text unchanged', () {
    expect(adminPlainTitle('plain text'), 'plain text');
  });
}
