import 'package:flutter_test/flutter_test.dart';

/// Waits for the event itself, never for a fixed time.
Future<void> waitFor(
  bool Function() done,
  String Function() what, {
  Duration limit = const Duration(seconds: 10),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!done()) {
    if (stopwatch.elapsed > limit) {
      fail('gave up after $limit: ${what()}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
