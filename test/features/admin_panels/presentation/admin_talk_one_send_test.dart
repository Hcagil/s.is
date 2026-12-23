import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/presentation/admin_talk_composer.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/spy_admin_draft_store.dart';
import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/domain/admin_answer.dart';

/// Every send waits for [hold], like a slow line; [waiting] counts the sends that started.
class HeldSendRepo extends FakeAdminRepository {
  Completer<void>? hold;
  int waiting = 0;
  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    if (message['kind'] == 'talk') {
      waiting++;
      await hold?.future;
    }
    return super.send(message);
  }
}

late HeldSendRepo repo;
late SpyAdminDraftStore spy;
late ProviderContainer container;

Future<void> _mount(
  WidgetTester tester,
  ProviderContainer c, {
  String? conv,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: AdminTalkComposer(conv: conv),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ProviderContainer makeContainer(SpyAdminDraftStore spy) {
  return ProviderContainer(
    overrides: [
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      adminDraftStoreProvider.overrideWithValue(spy),
    ],
  );
}

List<Object?> texts() => [
  for (final m in repo.sent)
    if (m['kind'] == 'talk') m['text'],
];

final box = find.byKey(const ValueKey('admin-talk-input'));
final button = find.byKey(const ValueKey('admin-talk-send'));

String boxText(WidgetTester t) => t.widget<TextField>(box).controller!.text;

Future<void> release(WidgetTester t) async {
  repo.hold!.complete();
  repo.hold = null;
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> leave(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() {
    repo = HeldSendRepo();
    spy = SpyAdminDraftStore();
  });

  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
      container.dispose();
    });
  }

  scene('1 many taps in one frame send one message', (tester) async {
    container = makeContainer(spy);
    repo.hold = Completer<void>();
    await _mount(tester, container, conv: 'c1');
    await tester.enterText(box, 'only once');
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.tap(button);
    }
    await tester.pump();
    await release(tester);
    expect(texts(), ['only once']);
    expect(boxText(tester), '');
  });

  scene('2 many taps while the send is on its way send one message', (
    tester,
  ) async {
    container = makeContainer(spy);
    repo.hold = Completer<void>();
    await _mount(tester, container, conv: 'c1');
    await tester.enterText(box, 'only once');
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.tap(button, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(repo.waiting, 1);
    await release(tester);
    expect(texts(), ['only once']);
  });

  scene(
    '3 the box is built again during the send: more taps do not send it again',
    (tester) async {
      container = makeContainer(spy);
      repo.hold = Completer<void>();
      await _mount(tester, container, conv: 'c1');
      await tester.enterText(box, 'only once');
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      expect(repo.waiting, 1, reason: 'setup: on its way');
      await leave(tester);
      await _mount(tester, container, conv: 'c1');
      for (var i = 0; i < 5; i++) {
        await tester.tap(button, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await release(tester);
      expect(texts(), ['only once']);
    },
  );

  scene(
    '4 a sent text does not come back: the box is built again during the send',
    (tester) async {
      container = makeContainer(spy);
      repo.hold = Completer<void>();
      await _mount(tester, container, conv: 'c1');
      await tester.enterText(box, 'only once');
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      expect(repo.waiting, 1);
      await leave(tester);
      await _mount(tester, container, conv: 'c1');
      await release(tester);
      expect(texts(), ['only once']);
      expect(boxText(tester), '');
      await tester.pump(const Duration(seconds: 1));
      expect(spy.saved, isEmpty);
    },
  );

  scene(
    '5 a sent text does not come back: the box is built again after the send',
    (tester) async {
      container = makeContainer(spy);
      repo.hold = Completer<void>();
      await _mount(tester, container, conv: 'c1');
      await tester.enterText(box, 'only once');
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      expect(repo.waiting, 1);
      await leave(tester);
      await release(tester);
      await _mount(tester, container, conv: 'c1');
      expect(texts(), ['only once']);
      expect(boxText(tester), '');
      expect(spy.saved, isEmpty);
    },
  );

  scene('6 a failed send keeps the text', (tester) async {
    container = makeContainer(spy);
    repo.hold = Completer<void>();
    await _mount(tester, container, conv: 'c1');
    await tester.enterText(box, 'only once');
    await tester.pump();
    repo.sendResult = const Err(NetworkFailure('x'));
    await tester.tap(button);
    await tester.pump();
    await release(tester);
    expect(boxText(tester), 'only once');
    await tester.pump(const Duration(seconds: 3));
    expect(spy.saved, {'talk:c1': 'only once'});
  });

  scene(
    '7 a failed send keeps the text when the box is built again during the send',
    (tester) async {
      container = makeContainer(spy);
      repo.hold = Completer<void>();
      await _mount(tester, container, conv: 'c1');
      await tester.enterText(box, 'only once');
      await tester.pump();
      repo.sendResult = const Err(NetworkFailure('x'));
      await tester.tap(button);
      await tester.pump();
      await leave(tester);
      await _mount(tester, container, conv: 'c1');
      await release(tester);
      expect(boxText(tester), 'only once');
      await tester.pump(const Duration(seconds: 3));
      expect(spy.saved, {'talk:c1': 'only once'});
    },
  );

  scene(
    '8 guard: the same text written again after the send is a second message',
    (tester) async {
      container = makeContainer(spy);
      repo.hold = Completer<void>();
      await _mount(tester, container, conv: 'c1');
      await tester.enterText(box, 'only once');
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      await release(tester);
      repo.hold = null;
      await tester.enterText(box, 'only once');
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      await tester.pump();
      expect(texts(), ['only once', 'only once']);
    },
  );

  scene('9 guard: another conversation can send while this one is on its way', (
    tester,
  ) async {
    container = makeContainer(spy);
    repo.hold = Completer<void>();
    await _mount(tester, container, conv: 'c1');
    await tester.enterText(box, 'only once');
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    await leave(tester);
    await _mount(tester, container, conv: 'c2');
    await tester.enterText(box, 'other');
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(repo.waiting, 2);
    await release(tester);
    expect(texts(), unorderedEquals(['only once', 'other']));
  });
}
