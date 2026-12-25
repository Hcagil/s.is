import 'rust/frb_generated.dart';

Future<void>? _ready;

/// Starts the Rust library once per isolate; safe to call from every user of
/// it (a second RustLib.init throws). A failed start is forgotten and retried.
Future<void> ensureRustLib() async {
  if (RustLib.instance.initialized) return;
  try {
    await (_ready ??= RustLib.init());
  } catch (_) {
    _ready = null;
    rethrow;
  }
}
