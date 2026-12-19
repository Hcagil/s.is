import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/mock_update.dart';

/// Does the zip work of a mock update (the real one is set in main.dart).
final mockUpdaterProvider = Provider<MockUpdater>(
  (ref) => const NoMockUpdater(),
);

/// Deletes inbox zips that no entry tracks and older than the given time (real one set in main.dart).
final mockSweepProvider =
    Provider<Future<void> Function(Set<String> tracked, DateTime before)>(
      (ref) => (tracked, before) async {},
    );

/// What happened to a live mock when a newer version arrived.
enum MockUpdateKind { updated, failed }

/// One update outcome for mock number [mock]; [entryId] is the new version's
/// file entry (updated only).
final class MockUpdateEvent {
  const MockUpdateEvent(this.mock, this.kind, [this.entryId]);

  final int mock;
  final MockUpdateKind kind;
  final String? entryId;
}

/// The latest update outcome; the open mock page listens for its own mock
/// number. Each event is a new object, so every one is delivered.
final adminMockUpdateProvider =
    NotifierProvider<AdminMockUpdate, MockUpdateEvent?>(AdminMockUpdate.new);

class AdminMockUpdate extends Notifier<MockUpdateEvent?> {
  @override
  MockUpdateEvent? build() => null;

  /// Publishes [e].
  void emit(MockUpdateEvent e) => state = e;
}
