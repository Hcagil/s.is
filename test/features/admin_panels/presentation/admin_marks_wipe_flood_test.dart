import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../../../support/marks_page_host.dart';
import '../../../support/mock_viewer_host.dart' show scene;
import '../../../support/talk_picker_host.dart' show TalkSession;

void main() {
  Iterable<String> kept(MarksPageHost m) =>
      m.h.drafts.saved.keys.where((k) => k.startsWith('marks'));

  Future<MarksPageHost> start(WidgetTester t) async {
    final m = MarksPageHost(
      extra: [sessionControllerProvider.overrideWith(TalkSession.new)],
    );
    m.h.container.listen(adminOwnerWipeProvider, (_, _) {});
    await m.h.container.read(sessionControllerProvider.future);
    await m.open(t);
    return m;
  }

  Future<void> signOut(WidgetTester t, MarksPageHost m) async {
    (m.h.container.read(sessionControllerProvider.notifier) as TalkSession)
        .emit(const SignedOut());
    await m.settle(t);
    await t.pump(const Duration(seconds: 1));
  }

  scene('signing out deletes the marks from the phone', (t) async {
    final m = await start(t);
    await m.mark(t, 1, 'rwr');
    await t.pump(const Duration(seconds: 1));
    await m.settle(t);
    expect(kept(m), isNotEmpty, reason: 'setup: the marks are kept');
    await signOut(t, m);
    expect(kept(m), isEmpty);
  });

  scene('signing out while the marks are being sent leaves nothing behind', (
    t,
  ) async {
    final m = await start(t);
    await m.mark(t, 1, 'rwr');
    await t.pump(const Duration(seconds: 1));
    await m.settle(t);
    final hold = Completer<void>();
    m.h.repo.hold = hold;
    await m.tapSend(t);
    await signOut(t, m);
    hold.complete();
    await m.settle(t);
    await t.pump(const Duration(seconds: 2));
    await m.settle(t);
    expect(kept(m), isEmpty, reason: 'the late answer writes nothing');
  });

  scene(
    'a page that reports without end: the same marks write nothing, changed marks are collected',
    (t) async {
      final m = await start(t);
      await m.mark(t, 1, 'rwr');
      await t.pump(const Duration(seconds: 1));
      await m.settle(t);
      await t.pump(const Duration(seconds: 2));
      await m.settle(t);
      final before = m.h.drafts.saves;
      for (var i = 0; i < 500; i++) {
        m.report!(1, 'rwr');
      }
      await t.pump(const Duration(seconds: 1));
      await m.settle(t);
      expect(m.h.drafts.saves, before, reason: 'unchanged marks');
      for (var i = 0; i < 500; i++) {
        m.report!(1, i.isEven ? 'rrr' : 'www');
      }
      await t.pump(const Duration(seconds: 1));
      await m.settle(t);
      expect(
        m.h.drafts.saves,
        lessThanOrEqualTo(before + 2),
        reason: 'collected into one write',
      );
      expect(
        m.h.drafts.saves,
        greaterThan(before),
        reason: 'the last marks are kept',
      );
      expect(m.lines, isEmpty, reason: 'nothing is sent without his tap');
    },
  );

  scene('marks that do not fit the mock are dropped', (t) async {
    final m = await start(t);
    final before = m.h.drafts.saves;
    for (final (n, marks) in [
      (1, 'rwrr'),
      (1, 'rw'),
      (3, 'rwr'),
      (0, 'rwr'),
      (1, 'rxr'),
      (1, ''),
    ]) {
      await m.mark(t, n, marks);
    }
    await t.pump(const Duration(seconds: 1));
    await m.settle(t);
    expect(m.sendButton, findsNothing);
    expect(kept(m), isEmpty);
    expect(m.h.drafts.saves, before);
  });
}
