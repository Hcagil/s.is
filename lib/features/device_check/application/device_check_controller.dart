import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import '../domain/device_tries.dart';

final deviceTriesProvider = Provider<DeviceTries>(
  (_) => throw UnimplementedError('override in main'),
);

/// True only when the server says so.
final deviceCheckAllowedProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  final session = ref.watch(sessionControllerProvider).value;
  if (session is! Allowed) return false;
  try {
    return await ref.read(deviceTriesProvider).allowed();
  } catch (_) {
    return false;
  }
});

class DeviceCheckState {
  const DeviceCheckState({
    this.results = const {},
    this.facts = '',
    this.running,
  });

  final Map<String, TryResult> results;
  final String facts;

  /// Row id of the try now running.
  final String? running;
}

class DeviceCheckController extends Notifier<DeviceCheckState> {
  bool _stopped = false;

  @override
  DeviceCheckState build() {
    ref.onDispose(() => _stopped = true);
    // No try may start before open() has cleared what is old.
    return const DeviceCheckState(running: 'open');
  }

  Future<void> open() async {
    final tries = ref.read(deviceTriesProvider);
    await tries.removeOld();
    final facts = await tries.phoneFacts();
    if (!ref.mounted) return;
    state = DeviceCheckState(results: state.results, facts: facts);
  }

  Future<void> run(
    String row,
    Future<TryResult> Function(DeviceTries tries, bool Function() stopped)
    action,
  ) async {
    if (state.running != null) return;
    _stopped = false;
    state = DeviceCheckState(
      results: state.results,
      facts: state.facts,
      running: row,
    );
    final watch = Stopwatch()..start();
    TryResult result;
    try {
      result = await action(ref.read(deviceTriesProvider), () => _stopped);
    } catch (e) {
      result = TryResult(TryState.doesNot, 'Error: other.', null, '$e');
    }
    if (!ref.mounted) return;
    state = DeviceCheckState(
      results: {...state.results, row: result.timed(watch.elapsed)},
      facts: state.facts,
    );
  }

  void stop() => _stopped = true;
}

final deviceCheckProvider =
    NotifierProvider.autoDispose<DeviceCheckController, DeviceCheckState>(
      DeviceCheckController.new,
    );
