// Nobody's last seen is shown or asked for until this phone knows my own wish.
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../support/fakes.dart';
import 'hide_last_seen_test.dart' hide main;
import 'last_seen_ui_test.dart' show longAgo, profile;
import 'share_wish_support.dart' show Store;

void main() {
  testWidgets(
    'no profile, nothing is kept: nothing is shown or asked, and the time comes once it is there',
    (t) async {
      final me = ProfileFake(profile: profile())..holdLoad();
      final p = Phone(me, Store());
      await pass(t, 60);
      expect(p.shown, isNotEmpty, reason: 'fixture: frames were drawn');
      expect(p.shown, everyElement(isNull), reason: 'a time was shown');
      expect(
        p.asked.questions,
        isEmpty,
        reason: 'asked without knowing my wish',
      );
      me.releaseLoad();
      await pass(t, 5);
      expect(p.now, equals(longAgo), reason: 'the profile says on');
      await end(t, p);
    },
  );

  testWidgets(
    'no profile, the kept wish cannot be read: nothing is shown or asked, and the time comes once it is there',
    (t) async {
      final me = ProfileFake(profile: profile())..holdLoad();
      final p = Phone(me, BrokenStore());
      await pass(t, 60);
      expect(p.shown, isNotEmpty, reason: 'fixture: frames were drawn');
      expect(p.shown, everyElement(isNull), reason: 'a time was shown');
      expect(
        p.asked.questions,
        isEmpty,
        reason: 'asked without knowing my wish',
      );
      me.releaseLoad();
      await pass(t, 5);
      expect(p.now, equals(longAgo), reason: 'the profile says on');
      await end(t, p);
    },
  );

  testWidgets(
    'the kept wish cannot be read and the profile says off: stays hidden',
    (t) async {
      final me = ProfileFake(profile: profile(lastSeen: false))..holdLoad();
      final p = Phone(me, BrokenStore());
      p.asked.lastSeenResult = Ok(longAgo); // even if the server gives a time
      await pass(t, 20);
      me.releaseLoad();
      await pass(t, 20);
      expect(p.shown, isNotEmpty, reason: 'fixture: frames were drawn');
      expect(p.shown, everyElement(isNull), reason: 'a time was shown');
      await end(t, p);
    },
  );
}
