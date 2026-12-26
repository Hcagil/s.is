import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

void main() {
  AdminFileEntry _baseEntry({
    required AdminFileDir dir,
    required AdminFileState state,
  }) {
    return AdminFileEntry(
      id: 'f1',
      dir: dir,
      name: 'a.pdf',
      size: 100,
      state: state,
      at: 1797508800,
      conv: 'c1',
    );
  }

  test('waits flag is preserved when set to true', () {
    final base = _baseEntry(
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
    );
    final e = AdminFileEntry.fromJson({...base.toJson(), 'waits': true});
    final again = AdminFileEntry.fromJson(e!.toJson());
    expect(again!.toJson()['waits'], true);
  });

  test('waits flag defaults to false when not set', () {
    final base = _baseEntry(
      dir: AdminFileDir.down,
      state: AdminFileState.ready,
    );
    final e = AdminFileEntry.fromJson(base.toJson());
    expect(e, isNotNull);
    expect(e!.toJson()['waits'], isNot(true));
  });
}
