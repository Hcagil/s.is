import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

void main() {
  group('parseAnswerResults conv field', () {
    test('ok:true with conv string keeps conv', () {
      final raw = [
        {'up_seq': 1, 'epoch': 1, 'ok': true, 'code': null, 'conv': 'c-89'},
      ];
      final results = parseAnswerResults(raw);
      expect(results, hasLength(1));
      final r = results.first;
      expect(r.ok, isTrue);
      expect(r.conv, 'c-89');
    });

    test('ok:true with missing conv key sets conv null', () {
      final raw = [
        {'up_seq': 1, 'epoch': 1, 'ok': true, 'code': null},
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('ok:true with conv null sets conv null', () {
      final raw = [
        {'up_seq': 1, 'epoch': 1, 'ok': true, 'code': null, 'conv': null},
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('ok:true with conv int discards conv', () {
      final raw = [
        {'up_seq': 1, 'epoch': 1, 'ok': true, 'code': null, 'conv': 5},
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('ok:true with conv list discards conv', () {
      final raw = [
        {
          'up_seq': 1,
          'epoch': 1,
          'ok': true,
          'code': null,
          'conv': ['c1'],
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('ok:true with conv map discards conv', () {
      final raw = [
        {
          'up_seq': 1,
          'epoch': 1,
          'ok': true,
          'code': null,
          'conv': {'a': 1},
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('ok:false always discards conv', () {
      final raw = [
        {
          'up_seq': 1,
          'epoch': 1,
          'ok': false,
          'code': 'bad_request',
          'conv': 'c-89',
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('ok:false with conv int discards conv', () {
      final raw = [
        {
          'up_seq': 1,
          'epoch': 1,
          'ok': false,
          'code': 'bad_request',
          'conv': 5,
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results.first.conv, isNull);
    });

    test('multiple entries preserve conv per entry', () {
      final raw = [
        {'up_seq': 1, 'epoch': 1, 'ok': true, 'code': null, 'conv': 'c-1'},
        {
          'up_seq': 2,
          'epoch': 1,
          'ok': false,
          'code': 'bad_request',
          'conv': 'c-2',
        },
      ];
      final results = parseAnswerResults(raw);
      expect(results, hasLength(2));
      expect(results[0].conv, 'c-1');
      expect(results[1].conv, isNull);
    });
  });
}
