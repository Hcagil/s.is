import 'dart:async';

import 'spy_admin_draft_store.dart';

/// A phone store whose reads wait while [gate] is set; each read answers what was stored when it was asked.
class GatedDraftStore extends SpyAdminDraftStore {
  GatedDraftStore([super.initial]);

  /// Completer used to gate reads.
  Completer<void>? gate;

  @override
  Future<Map<String, String>> load() async {
    loads++;
    final then = Map.of(saved);
    final localGate = gate;
    if (localGate != null) {
      await localGate.future;
    } else {
      await Future<void>.delayed(Duration.zero);
    }
    return then;
  }

  /// Starts gating reads.
  void hold() {
    gate = Completer<void>();
  }

  /// Releases the gate, allowing pending reads to continue.
  void release() {
    final localGate = gate;
    gate = null;
    localGate?.complete();
  }
}
