import 'dart:async';

/// Forces the order of a retry without waiting for time: timers created by
/// code started inside [run] wait until [fire].
class HeldTimers {
  final _held = <_HeldTimer>[];

  void run(void Function() body) {
    runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) {
          if (duration == Duration.zero) {
            return parent.createTimer(zone, duration, f);
          } else {
            final timer = _HeldTimer(this, () => zone.runGuarded(f));
            _held.add(timer);
            return timer;
          }
        },
      ),
    );
  }

  void fire() {
    final now = List.of(_held);
    _held.clear();
    for (final t in now) {
      t.callback();
    }
  }
}

class _HeldTimer implements Timer {
  _HeldTimer(this.owner, this.callback);

  final HeldTimers owner;
  final void Function() callback;

  @override
  void cancel() => owner._held.remove(this);

  @override
  bool get isActive => owner._held.contains(this);

  @override
  int get tick => 0;
}
