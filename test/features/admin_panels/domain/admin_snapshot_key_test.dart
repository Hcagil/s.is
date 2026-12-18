import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';

void main() {
  group('AdminSnapshot key handling', () {
    test('full strips key on file item, keeps other fields', () {
      final items = [
        AdminItem(
          id: 'f1',
          kind: 'file',
          seq: 1,
          removed: false,
          fields: {'path': 'p', 'key': 'SECRET-K', 'name': 'a.txt'},
        ),
      ];
      final snap = AdminSnapshot.full(items, cursor: 1, truncated: false);
      final json = snap.toJson();
      final itemFields = (json['items'] as List).first['fields'] as Map;
      expect(itemFields.containsKey('key'), false);
      expect(itemFields['path'], 'p');
      expect(itemFields['name'], 'a.txt');
    });

    test('full keeps key on non-file item', () {
      final items = [
        AdminItem(
          id: 'q1',
          kind: 'question',
          seq: 1,
          removed: false,
          fields: {'key': 'SECRET-K', 'text': 'What?'},
        ),
      ];
      final snap = AdminSnapshot.full(items, cursor: 1, truncated: false);
      final json = snap.toJson();
      final itemFields = (json['items'] as List).first['fields'] as Map;
      expect(itemFields['key'], 'SECRET-K');
      expect(itemFields['text'], 'What?');
    });

    test(
      'withDelta strips key on delta file item, base file stays without key',
      () {
        final base = AdminSnapshot.full(
          [
            AdminItem(
              id: 'f1',
              kind: 'file',
              seq: 1,
              removed: false,
              fields: {'path': 'p', 'name': 'a.txt'},
            ),
          ],
          cursor: 1,
          truncated: false,
        );
        final deltaItems = [
          AdminItem(
            id: 'f2',
            kind: 'file',
            seq: 2,
            removed: false,
            fields: {'path': 'q', 'key': 'SECRET-K', 'name': 'b.txt'},
          ),
        ];
        final snap = base.withDelta(deltaItems, 2);
        final json = snap.toJson();
        final items = json['items'] as List;
        final f1Fields =
            items.firstWhere((i) => i['id'] == 'f1')['fields'] as Map;
        final f2Fields =
            items.firstWhere((i) => i['id'] == 'f2')['fields'] as Map;
        expect(f1Fields.containsKey('key'), false);
        expect(f2Fields.containsKey('key'), false);
        expect(f2Fields['path'], 'q');
        expect(f2Fields['name'], 'b.txt');
      },
    );

    test('tryFromJson of old snapshot removes key from file item', () {
      final oldJson = {
        'cursor': 1,
        'truncated': false,
        'items': [
          {
            'id': 'f1',
            'kind': 'file',
            'seq': 1,
            'removed': false,
            'fields': {'path': 'p', 'key': 'SECRET-K', 'name': 'a.txt'},
          },
        ],
      };
      final snap = AdminSnapshot.tryFromJson(oldJson);
      expect(snap, isNotNull);
      final json = snap!.toJson();
      final itemFields = (json['items'] as List).first['fields'] as Map;
      expect(itemFields.containsKey('key'), false);
      expect(itemFields['path'], 'p');
      expect(itemFields['name'], 'a.txt');
    });

    test('jsonEncode of snapshot does not contain SECRET-K for file items', () {
      final items = [
        AdminItem(
          id: 'f1',
          kind: 'file',
          seq: 1,
          removed: false,
          fields: {'path': 'p', 'key': 'SECRET-K', 'name': 'a.txt'},
        ),
      ];
      final snap = AdminSnapshot.full(items, cursor: 1, truncated: false);
      final encoded = snap.toJson();
      final jsonString = encoded.toString();
      expect(jsonString.contains('SECRET-K'), false);
    });
  });
}
