// test/support/admin_link_repo.dart
import 'dart:async';

import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../features/admin_panels/application/admin_fakes.dart';

/// A server whose link answers come when the test says so; counts what reached it.
class LinkRepo extends FakeAdminRepository {
  Completer<void>? hold;
  int waiting = 0;
  int startCalls = 0;
  int confirmCalls = 0;

  /// What starting and confirming a link answer.
  Result<AdminStatus> linkAnswer = const Ok(
    AdminStatus(AdminLinkPhase.linked, epoch: 1),
  );

  Future<void> _wait() async {
    if (hold == null) return;
    waiting++;
    await hold!.future;
  }

  /// Lets every held answer go.
  void answer() {
    final h = hold!;
    hold = null;
    h.complete();
  }

  @override
  Future<Result<AdminStatus?>> status() async {
    await _wait();
    return super.status();
  }

  @override
  Future<Result<AdminStatus>> startLink() async {
    startCalls++;
    await _wait();
    return linkAnswer;
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async {
    confirmCalls++;
    await _wait();
    return linkAnswer;
  }
}
