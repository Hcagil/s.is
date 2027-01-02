import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import 'lost_switch_test.dart' hide main;
import 'share_wish_support.dart';

class Broken extends Store {
  @override
  Future<Set<ShareKind>> load(String userId) async =>
      throw const FormatException('broken');
}

Future<int> report(WidgetTester t, Phone p) async {
  final before = p.presence.touches;
  final done = p.c.read(lastSeenReporterProvider)();
  await flush(t);
  await done;
  return p.presence.touches - before;
}

void main() {
  testWidgets(
    'after a restart a kept last-seen wish stops the report before the first load',
    (t) async {
      final store = Store()..kept['u1'] = {ShareKind.lastSeen};
      final p = await open(t, Server()..down = true, store);
      expect(await report(t, p), 0);
      await close(t, p);
    },
  );

  testWidgets('after a restart another account wish does not stop the report', (
    t,
  ) async {
    final store = Store()..kept['u2'] = {ShareKind.lastSeen};
    final p = await open(t, Server(), store);
    expect(await report(t, p), greaterThan(0));
    await close(t, p);
  });

  testWidgets(
    'an unreadable wish keeps me private until the first profile load',
    (t) async {
      final p = await open(t, Server()..down = true, Broken());
      expect(await report(t, p), 0);
      await close(t, p);
    },
  );
}
