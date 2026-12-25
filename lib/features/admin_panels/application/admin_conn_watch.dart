import 'dart:async';

import 'admin_panels_state.dart';

/// Without one good read for this long the icon turns red.
const adminConnRedAfter = Duration(seconds: 20);

/// Back on screen with an older good read: ask at once.
const adminConnStaleAfter = Duration(seconds: 12);

/// Decides the colour of the connection icon over time.
final class AdminConnWatch {
  AdminConnWatch({required this._now, required this._show});

  final DateTime Function() _now;
  final void Function(AdminConn) _show;

  DateTime? _failingSince;
  DateTime? _lastGood;
  Timer? _red;
  int _directReads = 0;

  /// A round failed; [since] is when that round started.
  void failed(DateTime since) {
    _directReads = 0;
    _failingSince ??= since;
    final left = adminConnRedAfter - _now().difference(_failingSince!);
    if (left <= Duration.zero || (_red != null && !_red!.isActive)) {
      _show(AdminConn.offline);
      return;
    }
    _show(AdminConn.connecting);
    _red ??= Timer(left, () => _show(AdminConn.offline));
  }

  /// The road answered and the read is still running: no red while it runs.
  void hold() {
    _red?.cancel();
    _red = null;
  }

  /// A read worked. [shown] is the icon now; [direct] the road; [gone] the computer has not worked for too long.
  void read(AdminConn shown, {required bool direct, required bool gone}) {
    hold();
    _failingSince = null;
    _lastGood = _now();
    if (gone) {
      _directReads = 0;
      _show(AdminConn.offline);
      return;
    }
    if (!direct) {
      _directReads = 0;
      _show(AdminConn.cloud);
      return;
    }
    _directReads++;
    // Blue turns green only after two direct reads in a row, so it does not blink.
    _show(
      shown == AdminConn.cloud && _directReads < 2
          ? AdminConn.cloud
          : AdminConn.direct,
    );
  }

  /// The last good read is older than [adminConnStaleAfter].
  bool get stale =>
      _lastGood != null && _now().difference(_lastGood!) > adminConnStaleAfter;

  /// The app left the screen: the 20 s start anew on return.
  void pause() {
    hold();
    _failingSince = null;
  }

  /// Forget everything.
  void reset() {
    pause();
    _lastGood = null;
    _directReads = 0;
  }
}
