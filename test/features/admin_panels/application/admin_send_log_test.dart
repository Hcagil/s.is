// test/features/admin_panels/application/admin_send_log_test.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_send_log.dart';

void main() {
  late AdminSendLog log;
  final t0 = DateTime.utc(2026, 1, 1, 12);

  setUp(() {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    log = c.read(adminSendLogProvider);
  });

  int take(int n, DateTime at) {
    var count = 0;
    for (var i = 0; i < n; i++) {
      if (log.takeAuto(at)) count++;
    }
    return count;
  }

  void own(int n, DateTime at) {
    for (var i = 0; i < n; i++) {
      log.own(at);
    }
  }

  test(
    'the 30th automatic request in 15 minutes is allowed, the 31st is not',
    () {
      expect(take(30, t0), 30);
      expect(log.takeAuto(t0.add(const Duration(minutes: 1))), false);
    },
  );

  test('a place is free again after 15 minutes, not before', () {
    take(30, t0);
    expect(
      log.takeAuto(t0.add(const Duration(minutes: 14, seconds: 59))),
      false,
    );
    expect(take(31, t0.add(const Duration(minutes: 15, seconds: 1))), 30);
  });

  test('the window slides: only the old places come back', () {
    expect(take(15, t0), 15);
    expect(take(16, t0.add(const Duration(minutes: 10))), 15);
    expect(take(16, t0.add(const Duration(minutes: 15, seconds: 1))), 15);
    expect(take(16, t0.add(const Duration(minutes: 25, seconds: 1))), 15);
  });

  test('a refused request is not counted', () {
    take(30, t0);
    expect(take(100, t0.add(const Duration(minutes: 14))), 0);
    expect(take(30, t0.add(const Duration(minutes: 15, seconds: 1))), 30);
  });

  test('asked every 5 s for 3 hours: never over 30 in 15 minutes or 120 in 60 minutes', () {
    final allowedSeconds = <int>[];
    for (var s = 0; s < 10800; s += 5) {
      final time = t0.add(Duration(seconds: s));
      if (log.takeAuto(time)) allowedSeconds.add(s);
    }
    expect(allowedSeconds.length, greaterThan(300));
    for (var a in allowedSeconds) {
      final fifteen = allowedSeconds.where((x) => x >= a && x < a + 900).length;
      final sixty = allowedSeconds.where((x) => x >= a && x < a + 3600).length;
      expect(fifteen, lessThanOrEqualTo(30));
      expect(sixty, lessThanOrEqualTo(120));
    }
  });

  test('the last place before the reserve is used, the next is not', () {
    own(179, t0);
    expect(log.takeAuto(t0.add(const Duration(seconds: 1))), true);
    expect(log.takeAuto(t0.add(const Duration(seconds: 2))), false);
  });

  test(
    '180 own sends leave nothing for the app until 60 minutes have passed',
    () {
      own(180, t0);
      expect(
        log.takeAuto(t0.add(const Duration(minutes: 59, seconds: 59))),
        false,
      );
      expect(
        log.takeAuto(t0.add(const Duration(minutes: 60, seconds: 1))),
        true,
      );
    },
  );

  test('own and automatic requests count together for the reserve', () {
    own(150, t0);
    expect(take(30, t0), 30);
    expect(log.takeAuto(t0.add(const Duration(minutes: 16))), false);
    expect(log.takeAuto(t0.add(const Duration(minutes: 60, seconds: 1))), true);
  });

  test(
    'a clock that was moved back 2 hours does not stop the app for good',
    () {
      take(30, t0);
      expect(log.takeAuto(t0.subtract(const Duration(hours: 2))), true);
    },
  );
}
