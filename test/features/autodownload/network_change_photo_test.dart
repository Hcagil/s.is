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

import 'dart:async';

const me = Member(userId: 'u1', displayName: 'Maya');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

ProviderContainer scope({
  required DeviceFilesFake devices,
  required FileRepoFake repo,
  ProbeFake? probe,
  AutoDownloadSettings settings = const AutoDownloadSettings(),
  AutoDownloadStoreFake? store,
}) {
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_SignedIn.new),
      deviceFilesProvider.overrideWithValue(devices),
      attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
      chatFileRepositoryProvider.overrideWithValue(repo),
      networkProbeProvider.overrideWithValue(
        probe ?? ProbeFake(NetworkKind.wifi),
      ),
      initialAutoDownloadProvider.overrideWithValue(settings),
      autoDownloadStoreProvider.overrideWithValue(
        store ?? AutoDownloadStoreFake(settings),
      ),
    ],
  );
  c.listen(fileDownloadsProvider, (_, _) {});
  return c;
}

/// [scope] once the member is signed in, as the app is before any chat shows.
Future<ProviderContainer> scoped({
  required DeviceFilesFake devices,
  required FileRepoFake repo,
  ProbeFake? probe,
  AutoDownloadSettings settings = const AutoDownloadSettings(),
  AutoDownloadStoreFake? store,
}) async {
  final c = scope(
    devices: devices,
    repo: repo,
    probe: probe,
    settings: settings,
    store: store,
  );
  c.listen(sessionControllerProvider, (_, _) {});
  await c.read(sessionControllerProvider.future);
  await settle();
  return c;
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

class _Network extends ProbeFake {
  _Network(super.kind);
  final _c = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => _c.stream;
  void switchTo(NetworkKind? n) {
    kind = n;
    _c.add(null);
  }

  void switchSilently(NetworkKind? n) {
    kind = n;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<bool> gate(ProviderContainer c, String path) async {
    final s = c.listen(photoGateProvider(path), (_, _) {});
    final v = await c.read(photoGateProvider(path).future);
    s.close();
    return v;
  }

  Future<(ProviderContainer, _Network, FileRepoFake)> start(
    NetworkKind kind,
  ) async {
    final devices = DeviceFilesFake();
    final repo = FileRepoFake(devices: devices);
    final n = _Network(kind);
    final c = await scoped(
      devices: devices,
      repo: repo,
      probe: n,
      settings: const AutoDownloadSettings()
          .withKinds(NetworkKind.wifi, {
            MediaKind.photos,
            MediaKind.videos,
            MediaKind.audio,
            MediaKind.documents,
          })
          .withKinds(NetworkKind.mobile, <MediaKind>{})
          .withKinds(NetworkKind.roaming, <MediaKind>{}),
    );
    // The chat stays open: something on screen keeps watching a photo.
    c.listen(photoGateProvider('c1/prime.jpg'), (_, _) {});
    await c.read(photoGateProvider('c1/prime.jpg').future);
    return (c, n, repo);
  }

  group('network change download', () {
    test('Wi‑Fi → mobile: a new photo waits', () async {
      final (c, n, repo) = await start(NetworkKind.wifi);
      addTearDown(c.dispose);
      expect(await gate(c, 'c1/p1.jpg'), isTrue);
      n.switchTo(NetworkKind.mobile);
      await settle();
      expect(await gate(c, 'c1/p2.jpg'), isFalse);
    });

    test('mobile → Wi‑Fi: a new photo loads', () async {
      final (c, n, repo) = await start(NetworkKind.mobile);
      addTearDown(c.dispose);
      expect(await gate(c, 'c1/p1.jpg'), isFalse);
      n.switchTo(NetworkKind.wifi);
      await settle();
      expect(await gate(c, 'c1/p2.jpg'), isTrue);
    });
  });
}
