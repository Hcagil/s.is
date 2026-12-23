import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_dashboard.dart';
import 'package:sis/features/admin_panels/domain/admin_mock_about.dart';

void main() {
  test('full about survives tryParse then toJson', () {
    final about = AdminMockAbout.tryParse({
      'mock': 5,
      'name': 'Tag back',
      'version': 3,
    });
    expect(about, isNotNull);
    expect(about!.toJson(), {'mock': 5, 'name': 'Tag back', 'version': 3});
  });

  test('without a version, toJson has no key "version"', () {
    final about = AdminMockAbout.tryParse({'mock': 5, 'name': 'Tag back'});
    expect(about, isNotNull);
    final json = about!.toJson();
    expect(json.containsKey('version'), isFalse);
    expect(json, {'mock': 5, 'name': 'Tag back'});
  });

  test('mock bounds', () {
    final valid = [1, 999999];
    for (final v in valid) {
      final about = AdminMockAbout.tryParse({'mock': v, 'name': 'Tag back'});
      expect(about, isNotNull, reason: '$v');
    }
    final invalid = [0, -1, 1000000, true, '5', 5.5, null];
    for (final v in invalid) {
      final about = AdminMockAbout.tryParse({'mock': v, 'name': 'Tag back'});
      expect(about, isNull, reason: '$v');
    }
  });

  test('name bounds', () {
    final name60 = 'a' * 60;
    final about60 = AdminMockAbout.tryParse({'mock': 5, 'name': name60});
    expect(about60, isNotNull);
    final name61 = 'a' * 61;
    final about61 = AdminMockAbout.tryParse({'mock': 5, 'name': name61});
    expect(about61, isNull);
    final invalidNames = ['', '   ', 5, null];
    for (final n in invalidNames) {
      final about = AdminMockAbout.tryParse({'mock': 5, 'name': n});
      expect(about, isNull, reason: '$n');
    }
  });

  test('name with control characters is refused', () {
    final controlChars = ['\n', '\t', '\x00', '\x7f'];
    for (final c in controlChars) {
      final about = AdminMockAbout.tryParse({'mock': 5, 'name': 'Tag${c}back'});
      expect(about, isNull, reason: '$c');
    }
  });

  test('name with double quotes is kept unchanged', () {
    final about = AdminMockAbout.tryParse({'mock': 5, 'name': 'Tag "back"'});
    expect(about, isNotNull);
    expect(about!.toJson()['name'], 'Tag "back"');
  });

  test('version bounds', () {
    final valid = [1, 2147483647];
    for (final v in valid) {
      final about = AdminMockAbout.tryParse({
        'mock': 5,
        'name': 'Tag back',
        'version': v,
      });
      expect(about, isNotNull, reason: '$v');
    }
    final invalid = [0, -1, 2147483648, '3', true];
    for (final v in invalid) {
      final about = AdminMockAbout.tryParse({
        'mock': 5,
        'name': 'Tag back',
        'version': v,
      });
      expect(about, isNull, reason: '$v');
    }
  });

  test('extra keys are dropped', () {
    final about = AdminMockAbout.tryParse({
      'mock': 5,
      'name': 'Tag back',
      'version': 3,
      'x': 1,
    });
    expect(about, isNotNull);
    expect(about!.toJson().containsKey('x'), isFalse);
    expect(about.toJson(), {'mock': 5, 'name': 'Tag back', 'version': 3});
  });

  test('not a map returns null', () {
    final inputs = [null, 'x', 5, []];
    for (final input in inputs) {
      final about = AdminMockAbout.tryParse(input);
      expect(about, isNull, reason: '$input');
    }
  });

  test('dashboard good list', () {
    final dashboard = AdminDashboard.fromFields({
      'mock_approved': [
        {'n': 5, 'v': 3},
        {'n': 7, 'v': 1},
      ],
    });
    expect(dashboard.mockApproved, {5: 3, 7: 1});
  });

  test('dashboard absent or invalid fields give empty map', () {
    final cases = <Map<String, Object?>>[
      {},
      {'mock_approved': null},
      {'mock_approved': []},
      {'mock_approved': 'x'},
      {'mock_approved': 5},
      {'mock_approved': {}},
    ];
    for (final caseMap in cases) {
      final dashboard = AdminDashboard.fromFields(caseMap);
      expect(dashboard.mockApproved, isEmpty, reason: '$caseMap');
    }
  });

  test('dashboard with damaged elements beside one good one', () {
    final dashboard = AdminDashboard.fromFields({
      'mock_approved': [
        null,
        5,
        'x',
        {},
        {'n': 5},
        {'v': 1},
        {'n': '5', 'v': 1},
        {'n': 5, 'v': '1'},
        {'n': 7, 'v': 1},
      ],
    });
    expect(dashboard.mockApproved, {7: 1});
  });
}
