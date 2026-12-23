import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import 'admin_owner_wipe.dart';
import 'admin_panels_controller.dart';

/// True only when the server says this account is the owner (the Settings row shows only then).
final adminEntryProvider = FutureProvider.autoDispose<bool>((ref) async {
  final session = ref.watch(sessionControllerProvider).value;
  if (session is! Allowed) return false;

  final r = await ref.read(adminPanelsRepositoryProvider).status();
  // Only a clear "not the owner" wipes; a fault or no answer never does.
  // Before the session is confirmed the server says "empty" for the owner too.
  if (r case Ok(value: null) when session.confirmed) {
    unawaited(ref.read(adminWipeProvider)());
  }
  return switch (r) {
    Ok(:final value) => value != null,
    Err() => false,
  };
});
