import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_own_photo_rig.dart';

/// Helper that adds a caption to a line and optionally to its pointer.
AdminItem captioned(AdminItem line, {String? onLine, String? onPointer}) {
  final fields = Map<String, Object?>.from(line.fields);
  if (onLine != null) fields['caption'] = onLine;
  if (onPointer != null) {
    fields['file'] = {...photoPointer(), 'caption': onPointer};
  }
  return AdminItem(
    id: line.id,
    kind: line.kind,
    seq: line.seq,
    removed: line.removed,
    fields: fields,
  );
}

void main() {
  // Closes the app so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(OwnPhotoRig rig) body) {
    testWidgets(name, (tester) async {
      final rig = OwnPhotoRig(tester);
      await body(rig);
      await rig.stop();
    });
  }

  for (final road in [AdminRail.cloud]) {
    final r = road.name;
    scene('$r: an own photo that comes back shows the caption of its line', (
      rig,
    ) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      final line = ownLine('p1', fileId: 'abc', file: photoPointer());
      final captionedLine = captioned(line, onLine: 'Sea');
      rig.delta(road, [captionedLine]);
      await rig.poll();
      rig.expectHolds('p1');
      expect(photoCards, findsOneWidget, reason: 'setup');
      expect(
        find.descendant(of: photoCards, matching: find.text('Sea')),
        findsOneWidget,
      );
    });

    scene('$r: the caption on the pointer wins over the one on the line', (
      rig,
    ) async {
      rig.start(road);
      rig.full(road, []);
      await rig.openConversation();
      final line = ownLine('p1', fileId: 'abc', file: photoPointer());
      final captionedLine = captioned(
        line,
        onLine: 'Line',
        onPointer: 'Pointer',
      );
      rig.delta(road, [captionedLine]);
      await rig.poll();
      rig.expectHolds('p1');
      expect(photoCards, findsOneWidget, reason: 'setup');
      expect(
        find.descendant(of: photoCards, matching: find.text('Pointer')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: photoCards, matching: find.text('Line')),
        findsNothing,
      );
    });
  }
}
