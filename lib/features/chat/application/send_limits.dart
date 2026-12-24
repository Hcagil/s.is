import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';

/// When a waiting message is tried again (AWS Builders' Library, "Timeouts, retries and backoff with jitter").
abstract final class SendLimits {
  /// Tries the server may fail (5xx) before a message steps aside: the ones behind it go, and it is tried again when the person comes back to the app. 15 tries take about 5 minutes, so a short outage does not reorder a chat.
  static const triesBeforeAside = 15;

  /// The longest pause between two tries, also when the server asks for more.
  static const longestPause = Duration(minutes: 1);

  /// A try in which nothing moved for this long is given up and made again. Long, because a slow network may still be emptying the phone's own send buffer.
  static const stall = Duration(minutes: 2);

  /// Pauses in seconds without a connection: short, a message should leave soon after the network is back.
  static const offlineSteps = [1, 2, 4, 5];

  /// The pause after failed try number [attempt] (from 1). Without a connection: the fixed steps. A busy server: a random moment between that step and a limit that doubles every time, so phones do not come back together; Retry-After wins when it is longer. Never over [longestPause].
  static Duration pauseBefore(
    int attempt,
    NetworkFailure failure,
    Random random,
  ) {
    final floor = Duration(
      seconds: offlineSteps[min(attempt, offlineSteps.length) - 1],
    );
    if (failure.busy == null) return floor;
    final ceiling = min(1000 << min(attempt, 10), longestPause.inMilliseconds);
    final pause =
        floor +
        Duration(
          milliseconds: random.nextInt(ceiling - floor.inMilliseconds + 1),
        );
    final asked = failure.retryAfter ?? Duration.zero;
    final wait = asked > pause ? asked : pause;
    return wait < longestPause ? wait : longestPause;
  }
}

/// Renews the expired sign-in of this phone; null until main wires it (tests: the queue then only waits and tries again).
final renewSignInProvider = Provider<Future<void> Function()?>((_) => null);
