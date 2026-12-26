import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../../support/attach_flow.dart' show previewCaption;
import '../../../support/fakes.dart' show photoPng, pngBytes;
import '../../../support/mock_list_host.dart';
import '../../../support/shown_ids.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

const ask = 'Q-M-00001';

EditableText editable(WidgetTester t) => t.widget<EditableText>(
  find.descendant(
    of: k('admin-talk-input'),
    matching: find.byType(EditableText),
    matchRoot: true,
  ),
);

Future<MockListHost> openTwice(WidgetTester t, {int? cursor}) async {
  final h = MockListHost();
  h.gallery.loadResults['p0'] = PickedImage(
    bytes: Uint8List.fromList([...photoPng, 0]),
    contentType: 'image/jpeg',
    extension: 'jpg',
    preview: pngBytes,
  );
  await h.openPanels(t);
  await h.computer(
    t,
    (seq) => [
      AdminItem(
        id: 'm:m1',
        kind: 'talk',
        seq: seq,
        removed: false,
        fields: {
          'id': 'm1',
          'at': testNowSeconds - 100,
          'from': 'manager',
          'text': 'See $ask',
          'conv': 'c1',
        },
      ),
      AdminItem(
        id: 'q:$ask',
        kind: 'question',
        seq: seq,
        removed: false,
        fields: {
          'id': ask,
          'question': 'text $ask',
          'answers': ['a', 'b'],
          'conv': 'c1',
        },
      ),
    ],
  );
  await h.openTab(t, 'Talk');
  await h.tap(t, 'admin-conv-tile-c1');
  await h.go(t);
  await h.type(t, 'a few words');
  await t.pump(const Duration(seconds: 1));
  await h.go(t);
  expect(
    editable(t).focusNode.hasFocus,
    isTrue,
    reason: 'setup: the lower box has the focus',
  );
  if (cursor != null) {
    t.testTextInput.updateEditingValue(
      TextEditingValue(
        text: 'a few words',
        selection: TextSelection.collapsed(offset: cursor),
      ),
    );
    await h.go(t);
    expect(
      editable(t).controller.selection.baseOffset,
      cursor,
      reason: 'setup: the cursor is moved',
    );
  }
  await t.tapOnText(
    find.textRange.ofSubstring(shownId(ask), descendentOf: k('admin-msg-m1')),
  );
  await h.go(t);
  await h.tap(t, 'admin-question-conv-$ask');
  await h.go(t);
  expect(
    k('admin-bottom-bar').hitTestable(),
    findsNothing,
    reason: 'setup: a page lies above',
  );
  expect(h.box(t), 'a few words', reason: 'setup: the same words');
  return h;
}

Future<void> backBelow(WidgetTester t, MockListHost h) async {
  for (
    var i = 0;
    i < 4 && k('admin-bottom-bar').hitTestable().evaluate().isEmpty;
    i++
  ) {
    await t.binding.handlePopRoute();
    await h.go(t);
  }
  expect(
    k('admin-bottom-bar').hitTestable(),
    findsOneWidget,
    reason: 'setup: back at the lower box',
  );
  expect(
    editable(t).focusNode.hasFocus,
    isTrue,
    reason: 'setup: the lower box has the focus again',
  );
}

void main() {
  testWidgets(
    'words sent above as the caption of a photo are gone from the lower box',
    (t) async {
      final h = await openTwice(t);
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-photo-p0');
      expect(
        previewCaption(t),
        'a few words',
        reason: 'setup: the words are the caption',
      );
      await h.tap(t, 'preview-send');
      await h.go(t, 40);
      expect(h.fileMessages, hasLength(1), reason: 'setup: the photo is sent');
      expect(
        h.fileMessages.single.values,
        contains('a few words'),
        reason: 'setup: with the caption',
      );
      await backBelow(t, h);
      expect(h.box(t), isEmpty, reason: 'nothing to send twice');
      await t.pump(const Duration(seconds: 1));
      await h.go(t);
      expect(
        h.drafts.saved['talk:c1'] ?? '',
        isEmpty,
        reason: 'nothing stored',
      );
      await h.close(t);
    },
  );

  testWidgets('words deleted above are gone from the lower box', (t) async {
    final h = await openTwice(t);
    await h.type(t, '');
    await t.pump(const Duration(seconds: 1));
    await h.go(t);
    await backBelow(t, h);
    expect(h.box(t), isEmpty, reason: 'nothing to send twice');
    await t.pump(const Duration(seconds: 1));
    await h.go(t);
    expect(h.drafts.saved['talk:c1'] ?? '', isEmpty, reason: 'nothing stored');
    await h.close(t);
  });

  for (final (name, cursor, quick) in [
    ('at the end', null, false),
    ('in the middle', 5, false),
    ('at the end, Back at once', null, true),
  ]) {
    testWidgets(
      'the lower box, its cursor $name, takes the longer text and the next letter lands at its end',
      (t) async {
        final h = await openTwice(t, cursor: cursor);
        await h.type(t, 'a few words and more');
        if (!quick) {
          await t.pump(const Duration(seconds: 1));
          await h.go(t);
        }
        await backBelow(t, h);
        expect(
          h.box(t),
          'a few words and more',
          reason: 'setup: the longer text is taken',
        );
        final value = editable(t).controller.value;
        expect(value.selection.isValid, isTrue, reason: 'the box has a cursor');
        t.testTextInput.updateEditingValue(
          value.replaced(value.selection, '!'),
        );
        await t.pump();
        expect(
          h.box(t),
          'a few words and more!',
          reason: 'the letter lands at the end',
        );
        await h.close(t);
      },
    );
  }
}
