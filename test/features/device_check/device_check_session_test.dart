import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/device_check/application/device_check_controller.dart';
import 'package:sis/features/device_check/domain/device_tries.dart';
import 'package:sis/features/device_check/presentation/device_check_page.dart';
import 'package:sis/features/device_check/presentation/device_check_row.dart';

import '../../support/fakes.dart';
import 'device_check_row_test.dart'
    show Tries, mayaAccount, openSettings, overrides;

Future<void> pump(
  WidgetTester t,
  FakeAuth auth,
  Tries tries,
  Widget child,
) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...overrides(auth: auth),
        deviceTriesProvider.overrideWithValue(tries),
      ],
      child: child,
    ),
  );
  await t.pumpAndSettle();
}

class CopyTries extends Tries {
  CopyTries() : super(() async => true);
  @override
  Future<String> phoneFacts() async => 'Phone: FakeModel';
  @override
  Future<void> removeOld() async {}
  @override
  Future<TryResult> read(TestItem item) async =>
      const TryResult(TryState.works, 'read-answer');
}

void main() {
  testWidgets('with no session the app shows no row and no page', (
    WidgetTester t,
  ) async {
    final tries = Tries(() async => true);
    await pump(t, FakeAuth(session: false), tries, const SisApp());
    expect(find.byType(DeviceCheckRow), findsNothing);
    expect(find.byType(DeviceCheckPage), findsNothing);
    expect(find.text('Device check'), findsNothing);
    expect(tries.asked, 0);
  });

  testWidgets('with no session the row alone shows nothing', (
    WidgetTester t,
  ) async {
    final tries = Tries(() async => true);
    await pump(
      t,
      FakeAuth(session: false),
      tries,
      const MaterialApp(home: Scaffold(body: DeviceCheckRow())),
    );
    expect(find.text('Device check'), findsNothing);
    expect(tries.asked, 0);
  });

  testWidgets('signing out while the page is open removes it', (
    WidgetTester t,
  ) async {
    final auth = FakeAuth(session: true, member: mayaAccount);
    await pump(t, auth, CopyTries(), const SisApp());
    await openSettings(t);
    await t.tap(find.text('Device check'));
    await t.pumpAndSettle();
    expect(find.byType(DeviceCheckPage), findsOneWidget);
    final leaving = auth.signOut();
    await t.pump(const Duration(milliseconds: 10));
    await t.pumpAndSettle();
    await leaving;
    expect(find.byType(DeviceCheckPage), findsNothing);
    expect(find.text('Device check'), findsNothing);
  });

  testWidgets(
    'Copy results puts the results and nothing of the account on the clipboard',
    (WidgetTester t) async {
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var copied = '';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          });

      final auth = FakeAuth(session: true, member: mayaAccount);
      await pump(t, auth, CopyTries(), const SisApp());
      await openSettings(t);
      await t.tap(find.text('Device check'));
      await t.pumpAndSettle();
      await t.tap(find.text('Read').first);
      await t.pumpAndSettle();
      await t.tap(find.text('Copy results'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 3));

      expect(copied, contains('read-answer'));
      expect(copied, isNot(contains('maya@mail.test')));
      expect(copied, isNot(contains('Maya')));
    },
  );
}
