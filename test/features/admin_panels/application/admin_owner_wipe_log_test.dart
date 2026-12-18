// test/features/admin_panels/application/admin_owner_wipe_log_test.dart
@Tags(['vmservice'])
library;

import 'dart:developer';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../../../support/spy_admin_draft_store.dart';
import './admin_fakes.dart';
import './admin_file_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

/// Session controller used in tests.
/// Keeps a static initial value that can be set before each test.
class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  /// Emit a new session state.
  void emit(SessionState s) => state = AsyncData(s);
}

/// Helper that builds a ProviderContainer with the required overrides
/// and returns the container together with the fake objects used.
Future<ProviderContainer> scope(
  SessionState initial, {
  required FakeAdminRepository repo,
  required FakeAdminSnapshotStore snap,
  required FakeAdminSeenStore seen,
  SpyAdminDraftStore? drafts,
  AdminPanelsController Function()? panels,
}) async {
  _Session.initial = initial;
  final overrides = <Override>[
    sessionControllerProvider.overrideWith(_Session.new),
    adminPanelsRepositoryProvider.overrideWithValue(repo),
    adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
    adminSnapshotStoreProvider.overrideWithValue(snap),
    adminSeenStoreProvider.overrideWithValue(seen),
    adminFileTransferProvider.overrideWithValue(FakeAdminFileTransfer()),
  ];
  if (drafts != null) {
    overrides.add(adminDraftStoreProvider.overrideWithValue(drafts));
  }
  if (panels != null) {
    overrides.add(adminPanelsProvider.overrideWith(panels));
  }
  final c = ProviderContainer.test(overrides: overrides);
  // Listen to the wipe provider to trigger it.
  c.listen(adminOwnerWipeProvider, (_, _) {});
  // Wait for the session controller to finish building.
  await c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  return c;
}

class _ThrowingForgetRepo extends FakeAdminRepository {
  @override
  Future<void> forget() async {
    forgetCalls++;
    throw StateError('SECRET-leak-42');
  }
}

class _ThrowingDraftStore extends SpyAdminDraftStore {
  @override
  Future<void> clear() async {
    clears++;
    throw const FormatException('SECRET-leak-43');
  }
}

late VmService svc;
final records = <LogRecord>[];

Future<void> _waitForLog() async {
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

void _expectNoRecordWithMessageContaining(String substring) {
  expect(
    records.any((r) => r.message!.valueAsString!.contains(substring)),
    isFalse,
    reason: 'No log record should contain "$substring"',
  );
}

void _expectAllRecordsHaveNoError() {
  expect(
    records.every(
      (r) => r.error == null || r.error!.kind == InstanceKind.kNull,
    ),
    isTrue,
    reason: 'All log records should have no error object',
  );
}

void main() {
  setUpAll(() async {
    final uri = (await Service.getInfo()).serverWebSocketUri;
    if (uri == null) fail('run with flutter test --enable-vmservice');
    svc = await vmServiceConnectUri(uri.toString());
    svc.onLoggingEvent.listen((e) => records.add(e.logRecord!));
    await svc.streamListen(EventStreams.kLogging);
  });

  tearDownAll(() => svc.dispose());
  setUp(records.clear);

  test('one sis.adminWipe line, type only, no message text', () async {
    final snap = FakeAdminSnapshotStore();
    final seen = FakeAdminSeenStore();

    final c = await scope(
      const Allowed(me),
      repo: _ThrowingForgetRepo(),
      snap: snap,
      seen: seen,
      drafts: SpyAdminDraftStore(),
    );

    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await pumpEventQueue();
    await _waitForLog();

    final wipeLogs = records
        .where((r) => r.loggerName?.valueAsString == 'sis.adminWipe')
        .toList();

    expect(wipeLogs.length, 1);
    expect(
      wipeLogs.first.message!.valueAsString,
      'admin wipe failed: StateError',
    );
    _expectNoRecordWithMessageContaining('SECRET-leak-42');
    _expectAllRecordsHaveNoError();
  });

  test('drafts clear throws logs FormatException', () async {
    final repo = FakeAdminRepository();
    final snap = FakeAdminSnapshotStore();
    final seen = FakeAdminSeenStore();

    final c = await scope(
      const Allowed(me),
      repo: repo,
      snap: snap,
      seen: seen,
      drafts: _ThrowingDraftStore(),
    );

    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await pumpEventQueue();
    await _waitForLog();

    final wipeLogs = records
        .where((r) => r.loggerName?.valueAsString == 'sis.adminWipe')
        .toList();

    expect(wipeLogs.length, 1);
    expect(
      wipeLogs.first.message!.valueAsString,
      'admin wipe failed: FormatException',
    );
    _expectNoRecordWithMessageContaining('SECRET-leak-43');
    _expectAllRecordsHaveNoError();
  });

  test('no log when nothing fails', () async {
    final repo = FakeAdminRepository();
    final snap = FakeAdminSnapshotStore();
    final seen = FakeAdminSeenStore();

    final c = await scope(
      const Allowed(me),
      repo: repo,
      snap: snap,
      seen: seen,
      drafts: SpyAdminDraftStore(),
    );

    (c.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await pumpEventQueue();
    await _waitForLog();

    final wipeLogs = records
        .where((r) => r.loggerName?.valueAsString == 'sis.adminWipe')
        .toList();

    expect(wipeLogs.isEmpty, isTrue);
  });
}
