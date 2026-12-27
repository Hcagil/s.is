import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/mock_list_host.dart' show k;
import '../../../support/take_back_host.dart' show TakeBackHost;
import '../application/admin_fakes.dart' show FakeAdminRepository;
import 'admin_look_mock_refused_real_repo_test.dart' show until;
import 'admin_look_talk_more_test.dart' show newLookSheet;
import 'admin_mock_take_back_real_repo_test.dart' show RealRepoScene;

/// A computer that is on the cloud way and has no failed direct try to name.
class NoTryRepo extends FakeAdminRepository implements AdminMissRail {
  @override
  AdminDirectMiss? directMiss;
}

void main() {
  final title = find.text('No direct connection');
  final sign = k('admin-conn-cloud');

  group('over the real repository', () {
    setUp(() => RustLib.initMock(api: LinkRustApi()));
    tearDown(RustLib.dispose);

    testWidgets(
      'look 57: the direct try failed: a tap on the cloud sign slides up why, in the new look',
      (WidgetTester t) async {
        final s = RealRepoScene(direct: true);
        s.rig.doorHttp.cut = true; // the computer cannot be reached directly
        await s.start(t);
        expect(sign, findsOneWidget, reason: 'setup: on the cloud way');
        expect(
          s.rig.doorHttp.calls,
          isNotEmpty,
          reason: 'setup: the direct way was tried',
        );
        expect(title, findsNothing, reason: 'nothing opens by itself');
        await t.tap(sign);
        await until(
          t,
          s,
          'the page is open',
          () => title.evaluate().isNotEmpty,
        );
        await newLookSheet(t);
        expect(
          find
              .text(
                'Your computer did not answer in time. Check that Tailscale is on.',
              )
              .hitTestable(),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byWidgetPredicate(
              (w) => w is InkWell || w is ButtonStyleButton,
            ),
          ),
          findsNothing,
          reason: 'nothing on it to tap',
        );
        await t.drag(title, const Offset(0, 400));
        await until(t, s, 'slid away', () => title.evaluate().isEmpty);
        await s.h.close(t);
      },
    );

    testWidgets(
      'look 57: without a failed direct try a tap on the cloud sign opens nothing',
      (WidgetTester t) async {
        final h = TakeBackHost(panels: NoTryRepo());
        await h.start(t);
        await t.tap(sign);
        await h.go(t, 40);
        await t.pump(const Duration(seconds: 1));
        expect(title, findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        await h.close(t);
      },
    );
  });
}
