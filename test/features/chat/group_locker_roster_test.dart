// Whether a group is locked, and who is in it, as the phone tells it from the
// server's roster and its own memory.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/group_key_server.dart';

import '../../support/encrypted_send_fakes.dart';
import '../../support/security_code_fakes.dart';

class _Rosters implements GroupKeyServer {
  bool lockable = false;
  final members = <String>['me', 'bob'];
  int asked = 0;

  @override
  Future<Result<GroupRoster>> roster(String conversationId) async {
    asked++;
    return Ok(
      GroupRoster(
        lockable: lockable,
        locked: lockable,
        members: [for (final m in members) (userId: m, keys: null)],
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Me extends CurrentUserId {
  @override
  String? build() => 'me';
}

class _Sessions implements GroupEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Rosters server;
  late FakeSecurityCodeStore memory;
  late GroupLocker locker;

  setUp(() {
    server = _Rosters();
    memory = FakeSecurityCodeStore();
    final c = ProviderContainer.test(
      overrides: [
        currentUserIdProvider.overrideWith(_Me.new),
        groupEngineProvider.overrideWithValue(_Sessions()),
        groupKeyServerProvider.overrideWithValue(server),
        sessionEngineProvider.overrideWithValue(FakeSessionEngine()),
        cipherChatMemoryProvider.overrideWithValue(memory),
      ],
    );
    locker = c.read(groupLockerProvider);
  });

  test(
    'locked by somebody else a moment ago: asked again, not refused',
    () async {
      expect(await locker.locks('g'), isA<Ok<bool>>());
      server.lockable = true;
      memory.held['g'] = DateTime.utc(2026);
      final now = await locker.locks('g');
      expect(now, isA<Ok<bool>>());
      expect((now as Ok<bool>).value, isTrue);
      expect(server.asked, 2);
    },
  );

  test('one that held locked messages never takes readable ones', () async {
    memory.held['g'] = DateTime.utc(2026);
    final now = await locker.locks('g');
    expect((now as Err<bool>).failure, isA<PeerKeysMissingFailure>());
  });

  test('who just joined is found, a stranger is not', () async {
    expect(await locker.isMember('g', 'bob'), isTrue);
    server.members.add('cem');
    expect(await locker.isMember('g', 'cem'), isTrue);
    expect(await locker.isMember('g', 'xavier'), isFalse);
  });
}
