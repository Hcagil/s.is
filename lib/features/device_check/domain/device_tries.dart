/// Outcome kind of one try.
enum TryState { works, doesNot, notHere }

/// Outcome of one try, with its reason and how long it took.
class TryResult {
  const TryResult(this.state, this.reason, [this.time]);

  final TryState state;
  final String reason;
  final Duration? time;

  TryResult timed(Duration d) => TryResult(state, reason, d);
}

/// The two places a test item can be kept.
enum TestItem { synced, kept }

/// Temporary phone tries with random test bytes only.
abstract interface class DeviceTries {
  /// The server decides.
  Future<bool> allowed();

  Future<String> phoneFacts();

  /// Removes test items older than 7 days.
  Future<void> removeOld();

  Future<TryResult> write(TestItem item);
  Future<TryResult> read(TestItem item);
  Future<TryResult> delete(TestItem item);
  Future<TryResult> speed(int megabytes, bool Function() stopped);
}
