import 'dart:async';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_opener.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import 'package:sis/features/crypto/domain/session_engine.dart';

import 'encrypted_send_fakes.dart';
import 'fakes.dart';
import 'key_directory_fakes.dart';
import 'memory_send_queue_store.dart';

class Gate {
  final open = Completer<void>();
  bool reached = false;
  Future<void> wait() {
    reached = true;
    return open.future;
  }
}

class GatedChat extends ChatFake {
  GatedChat() : super(self: 'u1');
  Gate? gate;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    if (gate != null) await gate!.wait();
    return super.conversations();
  }
}

class GatedQueue extends MemorySendQueueStore {
  Gate? gate;
  bool fail = false;
  @override
  Future<QueuedCiphertext?> ciphertextOf(String userId, String id) async {
    if (gate != null) await gate!.wait();
    if (fail) throw StateError('read failed');
    return super.ciphertextOf(userId, id);
  }
}

class GatedKeys extends FakeEngine {
  GatedKeys(super.log);
  Gate? gate;

  @override
  Future<bool> verifyDevice(String userId, ClaimedKeys keys) async {
    if (gate != null) await gate!.wait();
    return super.verifyDevice(userId, keys);
  }
}

class GatedDir extends FakeKeyDirectory {
  GatedDir(super.log);
  Gate? identityGate;
  Gate? claimGate;

  @override
  Future<Result<ClaimedKeys?>> identity(String userId) async {
    if (identityGate != null) await identityGate!.wait();
    return super.identity(userId);
  }

  @override
  Future<Result<ClaimedKeys?>> claim(String userId) async {
    if (claimGate != null) await claimGate!.wait();
    return super.claim(userId);
  }
}

class GatedEngine extends FakeSessionEngine implements WriteProbe {
  GatedEngine({super.queue});
  Gate? encryptGate;
  Gate? outboundGate;
  Gate? probeGate;
  bool writable = true;

  @override
  Future<bool> canWrite() async {
    if (probeGate != null) await probeGate!.wait();
    return writable;
  }

  @override
  Future<Result<String>> createOutbound(
    String peerUserId,
    ClaimedKeys keys,
  ) async {
    if (outboundGate != null) await outboundGate!.wait();
    return super.createOutbound(peerUserId, keys);
  }

  @override
  Future<Result<LockedText>> encrypt(
    String peerUserId,
    String plaintext, {
    required String peerIdentityKey,
    PlaintextSave? save,
    QueueTarget? queue,
  }) async {
    if (encryptGate != null) await encryptGate!.wait();
    return super.encrypt(
      peerUserId,
      plaintext,
      peerIdentityKey: peerIdentityKey,
      save: save,
      queue: queue,
    );
  }
}

class GatedOpener implements MessageOpener {
  Gate? gate;
  int calls = 0;

  @override
  Future<void> openGroups() async {}

  @override
  Future<void> openWaiting(String peerUserId) async {
    calls++;
    if (gate != null) await gate!.wait();
  }

  @override
  Future<List<Message>> open(List<Message> rows, {bool fresh = false}) async =>
      rows;

  @override
  Stream<Message> get reopened => const Stream.empty();

  @override
  void forget(String id) {}
}
