import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

void main() {
  group('parseAnswerResults with rails key', () {
    test('ok:true with rails list', () {
      final raw = [
        {
          'up_seq': 44,
          'epoch': 3,
          'ok': true,
          'code': null,
          'rails': ['cloud', 'local'],
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results, hasLength(1));
      final r = results.first;
      expect(r.ok, isTrue);
      expect(r.upSeq, 44);
      expect(r.epoch, 3);
      expect(r.code, isNull);
    });

    test('ok:false with rails list', () {
      final raw = [
        {
          'up_seq': 44,
          'epoch': 3,
          'ok': false,
          'code': 'late',
          'rails': ['cloud', 'local'],
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results, hasLength(1));
      final r = results.first;
      expect(r.ok, isFalse);
      expect(r.upSeq, 44);
      expect(r.epoch, 3);
      expect(r.code, AdminAnswerCode.badRequest);
    });

    test('results with and without rails are equal field by field', () {
      final rawWithRails = [
        {
          'up_seq': 44,
          'epoch': 3,
          'ok': true,
          'code': null,
          'rails': ['cloud', 'local'],
        },
      ];
      final rawWithoutRails = [
        {
          'up_seq': 44,
          'epoch': 3,
          'ok': true,
          'code': null,
        },
      ];
      final withRails = parseAnswerResults(rawWithRails);
      final withoutRails = parseAnswerResults(rawWithoutRails);
      expect(withoutRails, hasLength(1));
      expect(withRails, hasLength(1));
      final r1 = withRails.first;
      final r2 = withoutRails.first;
      expect(r1.ok, r2.ok);
      expect(r1.upSeq, r2.upSeq);
      expect(r1.epoch, r2.epoch);
      expect(r1.code, r2.code);
    });

    test('two entries, one with rails, one without', () {
      final raw = [
        {
          'up_seq': 1,
          'epoch': 1,
          'ok': true,
          'code': null,
          'rails': ['local'],
        },
        {
          'up_seq': 2,
          'epoch': 1,
          'ok': false,
          'code': 'bad_request',
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results, hasLength(2));
      expect(results[0].upSeq, 1);
      expect(results[1].upSeq, 2);
    });
  });
}
