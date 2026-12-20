import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_write_option.dart';

void main() {
  group('asks to write', () {
    final trueCases = [
      'Change something (write what)',
      'Write it in the answer box',
      'WRITE the letters',
      'Remove some (Write which letters)',
      '  write it down',
      'Pick one (write)',
    ];

    for (final answer in trueCases) {
      test('returns true for "$answer"', () {
        expect(adminAnswerAsksToWrite(answer), isTrue);
      });
    }
  });

  group('does not ask to write', () {
    final falseCases = [
      'Rewrite',
      'Option A',
      'Overwrite it',
      '',
      'Please write it',
      'We write',
    ];

    for (final answer in falseCases) {
      test('returns false for "$answer"', () {
        expect(adminAnswerAsksToWrite(answer), isFalse);
      });
    }
  });
}
