// The search of the chat list finds messages. A message found in a staff chat
// carries the name of that chat, which comes from the server. The normal group
// in the same list is the control.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/initials.dart';

import '../../support/fakes.dart';
import '../../support/l10n.dart';
import '../../support/staff_name_app.dart';

Finder hitOf(String id) => byKey('list-search-result-$id');
Finder chatOf(String id) => byKey('conversation-$id');
final standIn = l10nTr.staffChatTitleFallback;

void groupHitIsRight(WidgetTester t) => expect(
  textsIn(t, hitOf('m-group')),
  contains(groupTitle),
  reason: 'control: a normal group shows its name',
);

bool draws(WidgetTester t, Finder f, String s) =>
    textsIn(t, f).any((x) => x.contains(s));

void main() {
  for (final (locale, name, standInOf) in [
    (const Locale('en'), staffEn, l10nEn.staffChatTitleFallback),
    (const Locale('tr'), staffTr, l10nTr.staffChatTitleFallback),
  ]) {
    testWidgets(
      '[${locale.languageCode}] a message found in a staff chat shows the server name of the chat',
      (WidgetTester t) async {
        await pumpStaffApp(
          t,
          staff: StaffRegistryFake(stored: staffNames()),
          locale: locale,
        );
        await searchList(t, 'zebra');
        expect(hitOf('m-staff'), findsOneWidget, reason: 'fixture');
        groupHitIsRight(t);
        expect(
          draws(t, hitOf('m-staff'), name),
          isTrue,
          reason: 'the hit does not show the name of the staff chat',
        );
        expect(
          draws(t, hitOf('m-staff'), standInOf),
          isFalse,
          reason: 'the hit shows the stand-in',
        );
      },
    );
  }

  testWidgets(
    'names that arrive while the search is open replace the stand-in',
    (WidgetTester t) async {
      final gate = Completer<void>();
      await pumpStaffApp(
        t,
        staff: StaffRegistryFake(
          refreshResult: Ok(staffNames()),
          refreshGate: gate,
        ),
      );
      await searchList(t, 'zebra');
      expect(
        draws(t, hitOf('m-staff'), standIn),
        isTrue,
        reason: 'fixture: no names yet',
      );
      gate.complete();
      await t.pumpAndSettle();
      groupHitIsRight(t);
      expect(
        draws(t, hitOf('m-staff'), staffTr),
        isTrue,
        reason: 'the stand-in stays although the name is known',
      );
    },
  );

  testWidgets(
    'the round picture of the hit has the first letters of the server name',
    (WidgetTester t) async {
      expect(
        initialsOf(staffTr),
        isNot(initialsOf(standIn)),
        reason: 'fixture',
      );
      await pumpStaffApp(t, staff: StaffRegistryFake(stored: staffNames()));
      await searchList(t, 'zebra');
      expect(
        textsIn(t, hitOf('m-group')),
        contains(initialsOf(groupTitle)),
        reason: 'control',
      );
      expect(
        textsIn(t, hitOf('m-staff')),
        contains(initialsOf(staffTr)),
        reason: 'the letters do not follow the name',
      );
    },
  );

  for (final (what, failure) in <(String, Failure)>[
    ('offline', const NetworkFailure('No connection', retryable: true)),
    ('refused', const DeniedFailure()),
  ]) {
    testWidgets('no names ($what): the stand-in is shown and nothing breaks', (
      WidgetTester t,
    ) async {
      await pumpStaffApp(
        t,
        staff: StaffRegistryFake(refreshResult: Err(failure)),
      );
      await searchList(t, 'zebra');
      expect(draws(t, hitOf('m-staff'), standIn), isTrue);
      expect(
        draws(t, hitOf('m-staff'), 'raw'),
        isFalse,
        reason: 'a raw row title is shown',
      );
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'started again without internet: the name kept on the phone is in the chat list and in the search',
    (WidgetTester t) async {
      await pumpStaffApp(
        t,
        staff: StaffRegistryFake(
          stored: staffNames(),
          refreshResult: const Err(
            NetworkFailure('No connection', retryable: true),
          ),
        ),
      );
      expect(
        draws(t, chatOf(staffId), staffTr),
        isTrue,
        reason: 'the list lost the name',
      );
      await searchList(t, 'zebra');
      expect(
        draws(t, hitOf('m-staff'), staffTr),
        isTrue,
        reason: 'the search lost the name',
      );
    },
  );
}
