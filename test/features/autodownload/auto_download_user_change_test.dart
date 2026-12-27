import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../../support/fakes.dart' show AttachmentCacheFake;
import '../../support/file_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

class _User extends CurrentUserId {
  @override
  String? build() => me.userId;

  void set(String? v) => state = v;
}

class _HeldProbe extends ProbeFake {
  _HeldProbe(super.kind);

  Completer<void>? hold;
  int heldAsks = 0;

  @override
  Future<NetworkKind?> current() async {
    if (hold != null) {
      heldAsks++;
      await hold!.future;
    }
    return super.current();
  }
}

final settings = const AutoDownloadSettings()
    .withKinds(NetworkKind.wifi, {
      MediaKind.photos,
      MediaKind.videos,
      MediaKind.audio,
      MediaKind.documents,
    })
    .withKinds(NetworkKind.mobile, <MediaKind>{})
    .withKinds(NetworkKind.roaming, <MediaKind>{});

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

Future<ProviderContainer> _scope(
  DeviceFilesFake devices,
  FileRepoFake repo,
  _HeldProbe probe,
) async {
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_SignedIn.new),
      currentUserIdProvider.overrideWith(_User.new),
      deviceFilesProvider.overrideWithValue(devices),
      attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
      chatFileRepositoryProvider.overrideWithValue(repo),
      networkProbeProvider.overrideWithValue(probe),
      initialAutoDownloadProvider.overrideWithValue(settings),
      autoDownloadStoreProvider.overrideWithValue(
        AutoDownloadStoreFake(settings),
      ),
    ],
  );
  c.listen(fileDownloadsProvider, (_, _) {});
  c.listen(currentUserIdProvider, (_, _) {});
  c.listen(sessionControllerProvider, (_, _) {});
  await c.read(sessionControllerProvider.future);
  await settle();
  return c;
}

void main() {
  test('the network answer comes while the same person is signed in: '
      'one download attempt', () async {
    final devices = DeviceFilesFake();
    final repo = FileRepoFake(devices: devices);
    final probe = _HeldProbe(NetworkKind.wifi);
    final c = await _scope(devices, repo, probe);

    final hold = Completer<void>();
    probe.hold = hold;
    c
        .read(fileDownloadsProvider.notifier)
        .auto(fileMessage('f1'), MediaKind.documents);
    await settle();

    expect(repo.downloads, isEmpty);
    expect(probe.heldAsks, greaterThan(0));

    hold.complete();
    await settle();

    expect(repo.downloads, hasLength(1));
  });

  test('between the question and the answer the person becomes null, '
      'then another person: no attempt', () async {
    final devices = DeviceFilesFake();
    final repo = FileRepoFake(devices: devices);
    final probe = _HeldProbe(NetworkKind.wifi);
    final c = await _scope(devices, repo, probe);

    final hold = Completer<void>();
    probe.hold = hold;
    c
        .read(fileDownloadsProvider.notifier)
        .auto(fileMessage('f1'), MediaKind.documents);
    await settle();

    expect(repo.downloads, isEmpty);
    expect(probe.heldAsks, greaterThan(0));

    (c.read(currentUserIdProvider.notifier) as _User).set(null);
    await settle();
    (c.read(currentUserIdProvider.notifier) as _User).set('u2');
    await settle();

    hold.complete();
    await settle();

    expect(repo.downloads, isEmpty);
  });
}
