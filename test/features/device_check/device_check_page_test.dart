// test/features/device_check/device_check_page_test.dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/device_check/domain/device_tries.dart';
import 'package:sis/features/device_check/application/device_check_controller.dart';
import 'package:sis/features/device_check/presentation/device_check_page.dart';

class Tries implements DeviceTries {
  final List<String> calls = [];
  Completer<void>? opening;
  Completer<TryResult>? speeding;
  bool Function()? stopped;
  TryResult drive = const TryResult(TryState.works, 'ok');

  @override
  Future<bool> allowed() async => true;

  @override
  Future<String> phoneFacts() async => 'Fake';

  @override
  Future<void> removeOld() async {
    calls.add('removeOld');
    return opening?.future ?? Future.value();
  }

  @override
  Future<TryResult> speed(int megabytes, bool Function() stop) async {
    calls.add('speed');
    stopped = stop;
    return speeding?.future ??
        Future.value(const TryResult(TryState.works, 'fast'));
  }

  @override
  Future<TryResult> askDrive() async {
    calls.add('askDrive');
    return Future.value(drive);
  }

  @override
  Future<TryResult> listDrive() async {
    calls.add('listDrive');
    return Future.value(const TryResult(TryState.works, 'ok'));
  }

  @override
  Future<TryResult> cleanUp() async {
    calls.add('cleanUp');
    return Future.value(const TryResult(TryState.works, 'ok'));
  }

  @override
  Future<TryResult> blockStoreStatus() async {
    calls.add('blockStoreStatus');
    return Future.value(const TryResult(TryState.works, 'ok'));
  }

  @override
  Future<TryResult> write(TestItem item) async {
    calls.add('write');
    return Future.value(const TryResult(TryState.works, 'ok'));
  }

  @override
  Future<TryResult> read(TestItem item) async {
    calls.add('read');
    return Future.value(const TryResult(TryState.works, 'ok'));
  }

  @override
  Future<TryResult> delete(TestItem item) async {
    calls.add('delete');
    return Future.value(const TryResult(TryState.works, 'ok'));
  }
}

Future<void> open(WidgetTester t, DeviceTries tries) async {
  t.view.physicalSize = const Size(800, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [deviceTriesProvider.overrideWithValue(tries)],
      child: const MaterialApp(home: DeviceCheckPage()),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> tap(WidgetTester t, String text) async {
  await t.tap(find.text(text).last, warnIfMissed: false);
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('buttons wait until opening is done', (t) async {
    final tries = Tries()..opening = Completer<void>();
    await open(t, tries);
    await tap(t, 'Test 5 MB');
    await tap(t, 'Ask Google');
    await tap(t, 'Clean up');
    await tap(t, 'Write');
    expect(tries.calls, ['removeOld']);
    tries.opening!.complete();
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await tap(t, 'Test 5 MB');
    expect(tries.calls, contains('speed'));
  });

  testWidgets('while one try runs the others are off', (t) async {
    final tries = Tries()..speeding = Completer<TryResult>();
    await open(t, tries);
    await tap(t, 'Test 5 MB');
    await tap(t, 'Ask Google');
    await tap(t, 'List');
    await tap(t, 'Clean up');
    await tap(t, 'Write');
    await tap(t, 'Test 5 MB');
    expect(tries.calls, ['removeOld', 'speed']);
    tries.speeding!.complete(const TryResult(TryState.works, 'done'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await tap(t, 'List');
    expect(tries.calls.last, 'listDrive');
  });

  testWidgets('Stop reaches the running speed test', (t) async {
    final tries = Tries()..speeding = Completer<TryResult>();
    await open(t, tries);
    await tap(t, 'Test 5 MB');
    expect(tries.stopped!(), isFalse);
    await tap(t, 'Stop');
    expect(tries.stopped!(), isTrue);
  });

  testWidgets('leaving the page stops the speed test', (t) async {
    final tries = Tries()..speeding = Completer<TryResult>();
    await open(t, tries);
    await tap(t, 'Test 5 MB');
    await t.pumpWidget(const SizedBox());
    expect(tries.stopped!(), isTrue);
  });

  testWidgets('Google is asked only after a tap on Ask Google, '
      'and a no shows its sentence', (t) async {
    final tries = Tries()
      ..drive = const TryResult(
        TryState.doesNot,
        'You said no, or closed the question. Nothing was allowed.',
      );
    await open(t, tries);
    await tap(t, 'Test 5 MB');
    await tap(t, 'List');
    await tap(t, 'Clean up');
    expect(tries.calls.contains('askDrive'), isFalse);
    await tap(t, 'Ask Google');
    expect(tries.calls.contains('askDrive'), isTrue);
    expect(
      find.textContaining('You said no, or closed the question.'),
      findsOneWidget,
    );
  });
}
