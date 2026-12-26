// A wipe of the panel files empties the camera folder once; a phone without that call does not stop the wipe.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_copies.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/data/external_picker_channel.dart';
import 'package:sis/main.dart' show adminCopiesOverrides;

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/talk_picker_host.dart';
import '../presentation/admin_talk_picture_card_test.dart' show sendPhoto;

const channel = MethodChannel('sis/external_picker');

void answer(Future<Object?> Function(MethodCall)? handler) {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(channel, handler);
  addTearDown(() => m.setMockMethodCallHandler(channel, null));
}

Future<void> happens(WidgetTester t, TalkPickerHost h, String how) async {
  if (how == 'signed out') {
    h.emit(const SignedOut());
  } else {
    h.repo.statusResult = how == 'unlinked'
        ? const Ok<AdminStatus?>(AdminStatus(AdminLinkPhase.unlinked, epoch: 0))
        : const Ok<AdminStatus?>(null);
    unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
  }
  await h.go(t, 40);
  expect(h.unlocked, isFalse, reason: 'setup: wiped');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final how in ['not the owner any more', 'unlinked', 'signed out']) {
    testWidgets('$how: each wipe empties the camera folder once', (t) async {
      var clears = 0;
      final h = TalkPickerHost(
        extra: [
          adminCaptureClearProvider.overrideWithValue(() async => clears++),
        ],
      );
      await h.open(t);
      expect(clears, 0, reason: 'setup');
      await happens(t, h, how);
      expect(h.transfer.wipes, greaterThan(0), reason: 'setup: wiped');
      expect(clears, h.transfer.wipes);
      await h.close(t);
    });
  }

  for (final (name, handler)
      in <(String, Future<Object?> Function(MethodCall)?)>[
        ('has no such call', null),
        (
          'answers an error',
          (_) async => throw PlatformException(code: 'busy'),
        ),
      ]) {
    testWidgets(
      'the real start, a phone that $name: the wipe goes on to its end',
      (t) async {
        answer(handler);
        final p = OwnFolderPhone();
        final h = TalkPickerHost(root: p.files, extra: adminCopiesOverrides());
        await h.open(t);
        await sendPhoto(t, h);
        await h.go(t);
        expect(p.copies, isNotEmpty, reason: 'setup');
        await happens(t, h, 'not the owner any more');
        expect(p.copies, isEmpty);
        expect(h.entries, isEmpty);
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }

  testWidgets('the real start: the wipe reaches the phone with clearCaptures', (
    t,
  ) async {
    final calls = <String>[];
    answer((call) async {
      calls.add(call.method);
      return null;
    });
    final p = OwnFolderPhone();
    final h = TalkPickerHost(root: p.files, extra: adminCopiesOverrides());
    await h.open(t);
    await happens(t, h, 'not the owner any more');
    expect(calls, ['clearCaptures']);
    await h.close(t);
  });

  test('clearCaptures ends on a phone without that call', () async {
    answer(null);
    await const ExternalPickerChannel().clearCaptures().timeout(
      const Duration(seconds: 5),
    );
  });
}
