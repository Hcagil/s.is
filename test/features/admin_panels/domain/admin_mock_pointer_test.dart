import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

import '../application/admin_file_fakes.dart';

/// Helper that builds a JSON map for a pointer, starting from a valid
/// down‑pointer and then overriding the view, mock and mockName keys.
Map<String, Object?> j({
  Object? view = 'preview',
  Object? mock = 12,
  Object? mockName = 'Login screen',
  bool omitMock = false,
  bool omitName = false,
}) {
  final base = testPointer(name: 'mock.zip', mime: 'application/zip').toJson();
  if (view != null) base['view'] = view;
  if (!omitMock) base['mock'] = mock;
  if (!omitName) base['mockName'] = mockName;
  return base;
}

AdminFilePointer p(Map<String, Object?> m) =>
    AdminFilePointer.tryParse(m, AdminFileDir.down)!;

void main() {
  group('pointer mock rules', () {
    test('valid mock fields with view preview make a mock', () {
      final p1 = p(j());
      expect(p1.preview, true);
      expect(p1.mock, 12);
      expect(p1.mockName, 'Login screen');
    });

    test('bounds 1 and 999999 accepted', () {
      final p1 = p(j(mock: 1));
      final p2 = p(j(mock: 999999));
      expect(p1.preview, true);
      expect(p1.mock, 1);
      expect(p2.preview, true);
      expect(p2.mock, 999999);
    });

    test('mock 0, 1000000, -1 are normal files', () {
      for (final v in [0, 1000000, -1]) {
        final p1 = p(j(mock: v));
        expect(p1.preview, false);
        expect(p1.mock, null);
      }
    });

    test('mock as string or double is a normal file', () {
      for (final v in ['12', 12.5]) {
        final p1 = p(j(mock: v));
        expect(p1.preview, false);
        expect(p1.mock, null);
      }
    });

    test('mockName 60 units accepted, 61 and empty refused', () {
      final sixty = 'a' * 60;
      final sixtyOne = 'a' * 61;
      final p1 = p(j(mockName: sixty));
      final p2 = p(j(mockName: sixtyOne));
      final p3 = p(j(mockName: ''));
      expect(p1.preview, true);
      expect(p1.mockName, sixty);
      expect(p2.preview, false);
      expect(p2.mockName, null);
      expect(p3.preview, false);
      expect(p3.mockName, null);
    });

    test('mockName control characters refused', () {
      final chars = [
        '\n',
        '\t',
        '\x00',
        '\x1f',
        '\x7f',
        '\u0085',
        '\u2028',
        '\u2029',
      ];
      for (final c in chars) {
        final p1 = p(j(mockName: 'a${c}b'));
        expect(p1.preview, false);
        expect(p1.mockName, null);
      }
      // non‑ASCII letters are allowed
      final p2 = p(j(mockName: 'Giriş ekranı'));
      expect(p2.preview, true);
      expect(p2.mockName, 'Giriş ekranı');
    });

    test('mockName not a string is a normal file', () {
      final p1 = p(j(mockName: 5));
      expect(p1.preview, false);
      expect(p1.mockName, null);
    });

    test('view preview without mock fields is a normal file', () {
      final p1 = p(j(omitMock: true, omitName: true));
      expect(p1.preview, false);
      expect(p1.mock, null);
      expect(p1.mockName, null);

      final p2 = p(j(omitName: true));
      expect(p2.preview, false);
      expect(p2.mock, null);
      expect(p2.mockName, null);

      final p3 = p(j(omitMock: true));
      expect(p3.preview, false);
      expect(p3.mock, null);
      expect(p3.mockName, null);
    });

    test('mock fields without view are ignored', () {
      final p1 = p(j(view: null));
      expect(p1.preview, false);
      expect(p1.mock, null);
      expect(p1.mockName, null);
    });

    test('other view value ignores mock fields', () {
      final p1 = p(j(view: 'other'));
      expect(p1.preview, false);
      expect(p1.mock, null);
      expect(p1.mockName, null);
    });

    test('every case still parses as a file', () {
      final cases = [
        j(mock: 0),
        j(mock: 1000000),
        j(mock: -1),
        j(mock: '12'),
        j(mock: 12.5),
        j(omitMock: true, omitName: true),
        j(view: null),
        j(view: 'other'),
      ];
      for (final m in cases) {
        final p1 = AdminFilePointer.tryParse(m, AdminFileDir.down);
        expect(p1, isNotNull);
        expect(p1!.name, 'mock.zip');
      }
    });

    test('toJson round trip keeps the mock', () {
      final p1 = p(j());
      final json = p1.toJson();
      expect(json['view'], 'preview');
      expect(json['mock'], 12);
      expect(json['mockName'], 'Login screen');
      final p2 = AdminFilePointer.tryParse(json, AdminFileDir.down)!;
      expect(p2.mock, 12);
      expect(p2.preview, true);
    });

    test('a plain pointer toJson has no view, mock or mockName keys', () {
      final p1 = testPointer();
      final json = p1.toJson();
      expect(json.containsKey('view'), false);
      expect(json.containsKey('mock'), false);
      expect(json.containsKey('mockName'), false);
    });

    test('older builds see the same file fields', () {
      final p1 = p(j());
      final json = Map<String, Object?>.from(p1.toJson());
      json.remove('view');
      json.remove('mock');
      json.remove('mockName');
      expect(
        json,
        testPointer(name: 'mock.zip', mime: 'application/zip').toJson(),
      );
    });
  });

  group('entry mock rules', () {
    test('stored mock entry round trip', () {
      final e = AdminFileEntry(
        id: 'f1',
        dir: AdminFileDir.down,
        name: 'mock.zip',
        size: 100,
        state: AdminFileState.ready,
        at: 1000,
        localPath: '/x/in/a.zip',
        preview: true,
        mock: 12,
        mockName: 'Login screen',
      );
      final f = AdminFileEntry.fromJson(e.toJson())!;
      expect(f.isMock, true);
      expect(f.mock, 12);
      expect(f.mockName, 'Login screen');
      expect(f.opensPreview, true);
    });

    test(
      'old stored preview entry without mock fields loads as a normal file',
      () {
        final e = AdminFileEntry(
          id: 'f1',
          dir: AdminFileDir.down,
          name: 'mock.zip',
          size: 100,
          state: AdminFileState.ready,
          at: 1000,
          localPath: '/x/in/a.zip',
          preview: true,
          mock: 12,
          mockName: 'Login screen',
        );
        final m = Map<String, Object?>.from(e.toJson());
        m.remove('mock');
        m.remove('mockName');
        final f = AdminFileEntry.fromJson(m)!;
        expect(f.preview, false);
        expect(f.isMock, false);
        expect(f.opensPreview, false);
      },
    );

    test('stored mock as a string loads as a normal file', () {
      final e = AdminFileEntry(
        id: 'f1',
        dir: AdminFileDir.down,
        name: 'mock.zip',
        size: 100,
        state: AdminFileState.ready,
        at: 1000,
        localPath: '/x/in/a.zip',
        preview: true,
        mock: 12,
        mockName: 'Login screen',
      );
      final m = Map<String, Object?>.from(e.toJson());
      m['mock'] = '12';
      final f = AdminFileEntry.fromJson(m)!;
      expect(f.preview, false);
      expect(f.isMock, false);
    });

    test('an up entry is never a mock', () {
      final upEntry = AdminFileEntry(
        id: 'f1',
        dir: AdminFileDir.up,
        name: 'mock.zip',
        size: 100,
        state: AdminFileState.ready,
        at: 1000,
        localPath: '/x/in/a.zip',
        preview: true,
        mock: 12,
        mockName: 'Login screen',
      );
      final json = Map<String, Object?>.from(upEntry.toJson());
      json['view'] = 'preview';
      json['mock'] = 12;
      json['mockName'] = 'Login screen';
      final f = AdminFileEntry.fromJson(json);
      // an up entry may load, but it is never a mock
      expect(f?.isMock ?? false, false);
    });

    test('isMock needs both fields', () {
      final e = AdminFileEntry(
        id: 'f1',
        dir: AdminFileDir.down,
        name: 'mock.zip',
        size: 100,
        state: AdminFileState.ready,
        at: 1000,
        localPath: '/x/in/a.zip',
        preview: true,
        mock: 12,
      );
      expect(e.isMock, false);
    });
  });

  test('bidi and zero-width characters are refused in mockName', () {
    final chars = [
      0x200B,
      0x200C,
      0x200D,
      0x200E,
      0x200F,
      0x202A,
      0x202E,
      0x2060,
      0x2061,
      0x2062,
      0x2063,
      0x2064,
      0x061C,
      0x2066,
      0x2069,
      0xFEFF,
    ];
    for (final c in chars) {
      final name = 'a${String.fromCharCode(c)}b';
      final q = p(j(mockName: name));
      expect(q.preview, false);
      expect(q.mockName, null);
    }
  });

  test('stored entries with bad mock fields load as a plain file', () {
    final base = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'mock.zip',
      size: 100,
      state: AdminFileState.ready,
      at: 1000,
      localPath: '/x/in/a.zip',
      preview: true,
      mock: 12,
      mockName: 'Login screen',
    );
    final baseJson = base.toJson();
    final changes = [
      {'mock': 0},
      {'mock': 1000000},
      {'mockName': ''},
      {'mockName': 'a' * 61},
      {'mockName': 'a\u202Eb'},
      {'mockName': 'a\nb'},
    ];
    for (final change in changes) {
      final json = Map<String, Object?>.from(baseJson)..addAll(change);
      final f = AdminFileEntry.fromJson(json)!;
      expect(f.preview, false);
      expect(f.isMock, false);
      expect(f.mock, null);
    }
  });
}
