import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/method_channel_back_swipe.dart';
import 'package:sis/features/chat/presentation/crop_frame.dart';
import 'package:sis/features/chat/presentation/free_crop_screen.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../support/crop_grip_rig.dart';
import '../../support/crop_fakes.dart';
import '../../support/chat_launcher.dart' show phoneView;

import 'package:sis/features/chat/application/back_swipe_exclusion.dart';

/// Helper that opens the crop screen with the given [keep] callback and
/// optional width/height. It uses the same overrides as [openGrip] but
/// also overrides [backSwipeExclusionProvider].
Future<void> openWith(
  WidgetTester t,
  void Function(Int32List) keep, {
  int w = 1000,
  int h = 1000,
}) async {
  phoneView(t);
  final source = (await t.runAsync(() => gripPhoto(w, h)))!;
  await t.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        photoCropRendererProvider.overrideWithValue(RendererFake()),
        backSwipeExclusionProvider.overrideWithValue(keep),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: sisTheme(Brightness.light),
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => openFreeCropScreen(context, source),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.byKey(const ValueKey('open')));
  await t.pump();
  for (var i = 0; i < 5; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.pumpAndSettle();
}

/// Expected list of ints (physical pixels) for the current frame.
List<int> expected(WidgetTester t) => [
  for (final a in backSwipeAreas(frameRect(t)))
    for (final v in [a.left, a.top, a.right, a.bottom]) (v * 2.625).round(),
];

void main() {
  testWidgets('1. after open (square photo)', (WidgetTester t) async {
    final sent = <List<int>>[];
    await openWith(t, (r) => sent.add(List.of(r)));
    expect(sent.last, equals(expected(t)));
    expect(sent.last.length, equals(24));
  });

  testWidgets('2. after drag', (WidgetTester t) async {
    final sent = <List<int>>[];
    await openWith(t, (r) => sent.add(List.of(r)));
    final before = List.of(sent.last);
    await dragFrom(
      t,
      frameRect(t).topLeft + const Offset(10, 10),
      const Offset(50, 50),
    );
    expect(sent.last, equals(expected(t)));
    expect(sent.last, isNot(equals(before)));
  });

  testWidgets('3. wide photo with ratio changes', (WidgetTester t) async {
    final sent = <List<int>>[];
    await openWith(t, (r) => sent.add(List.of(r)), w: 2000, h: 1000);
    final keys = [
      const ValueKey('crop-chip-2'),
      const ValueKey('crop-free-reset'),
      const ValueKey('crop-free-rotate'),
    ];
    List<int> prev = List.of(sent.last);
    for (final key in keys) {
      await t.tap(find.byKey(key));
      await t.pumpAndSettle();
      expect(sent.last, equals(expected(t)));
      expect(sent.last, isNot(equals(prev)));
      prev = List.of(sent.last);
    }
  });

  testWidgets('4. cancel', (WidgetTester t) async {
    final sent = <List<int>>[];
    await openWith(t, (r) => sent.add(List.of(r)));
    await t.tap(find.byKey(const ValueKey('crop-free-cancel')));
    await t.pumpAndSettle();
    expect(sent.last, isEmpty);
  });

  testWidgets('5. lifecycle', (WidgetTester t) async {
    final sent = <List<int>>[];
    await openWith(t, (r) => sent.add(List.of(r)));
    final before = List.of(sent.last);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    expect(sent.last, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(sent.last, equals(before));
  });

  testWidgets('6. no platform part', (WidgetTester t) async {
    await openWith(t, keepFromBackSwipe, w: 1000, h: 1000);
    await dragFrom(
      t,
      frameRect(t).topLeft + const Offset(10, 10),
      const Offset(50, 50),
    );
    await t.tap(find.byKey(const ValueKey('crop-free-cancel')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('crop-free-frame')), findsNothing);
  });

  testWidgets('7. mock handler throws', (WidgetTester t) async {
    final sent = <List<int>>[];
    final channel = const MethodChannel('sis/external_picker');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'setBackSwipeExclusion') {
        sent.add(List<int>.from(call.arguments as Int32List));
      }
      throw PlatformException(code: 'x');
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await openWith(t, keepFromBackSwipe, w: 1000, h: 1000);
    await dragFrom(
      t,
      frameRect(t).topLeft + const Offset(10, 10),
      const Offset(50, 50),
    );
    await t.tap(find.byKey(const ValueKey('crop-free-cancel')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(sent.isNotEmpty, isTrue);
  });

  testWidgets('8. mock handler records calls', (WidgetTester t) async {
    final calls = <MethodCall>[];
    final channel = const MethodChannel('sis/external_picker');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await openWith(t, keepFromBackSwipe, w: 1000, h: 1000);
    expect(calls.last.method, equals('setBackSwipeExclusion'));
    expect(calls.last.arguments, equals(Int32List.fromList(expected(t))));
    await t.tap(find.byKey(const ValueKey('crop-free-cancel')));
    await t.pumpAndSettle();
    expect(calls.last.arguments, equals(Int32List.fromList([])));
  });
}
