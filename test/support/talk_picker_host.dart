import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/application/admin_entry_provider.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/presentation/admin_entry_button.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/gallery.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import '../features/admin_panels/application/admin_file_fakes.dart';
import 'crop_fakes.dart';
import 'fakes.dart' show ChatFake, ExternalPickerFake, GalleryFake, photoPng;
import 'file_fakes.dart';
import 'saved_admin_file_store.dart';
import 'spy_admin_draft_store.dart';
import 'talk_transfer_fake.dart';
import 'video_fakes.dart';
import 'video_gallery_fakes.dart';

const talkBridge = '11111111-2222-4333-8444-555555555555';

const talkMember = Member(userId: 'u1', displayName: 'Maya');

class TalkSession extends SessionController {
  TalkSession([this.first = const Allowed(talkMember)]);
  final SessionState first;

  @override
  Future<SessionState> build() async => first;
  void emit(SessionState s) => state = AsyncData(s);
}

final _dash = AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {'working': [], 'sessions': [], 'bridge_uid': talkBridge},
);

final _conv = AdminItem(
  id: 'c:c1',
  kind: 'talk',
  seq: 1,
  removed: false,
  fields: {
    'id': 'c1',
    'topic': 'Topic',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
  },
);

/// The real Admin Panels screen on its Talk conversation, over fakes of every boundary.
class TalkPickerHost {
  TalkPickerHost({
    List<String> photoIds = const ['p0', 'p1', 'p2'],
    VideoGalleryFake? videoGallery,
    DeviceVideosFake? videos,
    AdminFileStore? store,
    Directory? root,
    this.realEntry = false,
    this.panels,
    this.brightness = Brightness.light,
    bool listening = true,
    SpyAdminDraftStore? drafts,
    SessionState session = const Allowed(talkMember),
    List<Override> extra = const [],
  }) : root = root ?? Directory.systemTemp.createTempSync('talk_picker'),
       store = store ?? SavedAdminFileStore(),
       drafts = drafts ?? SpyAdminDraftStore(),
       videos = videos ?? DeviceVideosFake() {
    gallery.photos = [for (final id in photoIds) GalleryPhoto(id)];
    for (final id in photoIds) {
      gallery.thumbnails[id] = photoPng;
    }
    files = DeviceFilesFake(onDisk: true, root: this.root.path);
    container = ProviderContainer(
      overrides: [
        ...videoOverrides(videos: this.videos),
        chatRepositoryProvider.overrideWithValue(ChatFake()),
        if (!realEntry) adminEntryProvider.overrideWith((ref) async => true),
        adminPanelsRepositoryProvider.overrideWithValue(panels ?? repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
        adminClockProvider.overrideWithValue(() => now),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(this.store),
        deviceFilesProvider.overrideWithValue(files),
        sessionControllerProvider.overrideWith(() => TalkSession(session)),
        adminDraftStoreProvider.overrideWithValue(this.drafts),
        galleryProvider.overrideWithValue(gallery),
        externalPickerProvider.overrideWithValue(picker),
        photoCropRendererProvider.overrideWithValue(renderer),
        videoGridEnabledProvider.overrideWithValue(videoGallery != null),
        if (videoGallery != null)
          videoGalleryProvider.overrideWithValue(videoGallery),
        ...extra,
      ],
    );
    if (listening) {
      container.listen(adminPanelsProvider, (_, _) {});
      container.listen(adminFilesProvider, (_, _) {});
    }
    container.listen(adminOwnerWipeProvider, (_, _) {});
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [_dash, _conv]),
      ],
    ];
  }

  /// What the computer always sends: the dashboard and the conversation.
  List<AdminItem> get items => [_dash, _conv];

  /// The app itself asks the server who the owner is, as at home; false: yes without asking.
  /// With listening false nothing reads the panels or the file list before the app does.
  final bool realEntry;

  /// The real repository, when a test brings one; null: the fake [repo].
  final AdminPanelsRepository? panels;

  /// The look of the app.
  final Brightness brightness;

  final Directory root;
  final AdminFileStore store;
  final repo = FakeAdminRepository();
  final unlock = FakeAdminUnlock();
  final transfer = TalkTransfer();
  final gallery = GalleryFake();
  final picker = ExternalPickerFake();
  final renderer = RendererFake();
  final DeviceVideosFake videos;
  late final DeviceFilesFake files;
  final SpyAdminDraftStore drafts;
  DateTime now = DateTime.fromMillisecondsSinceEpoch(
    testNowSeconds * 1000,
    isUtc: true,
  );
  late final ProviderContainer container;

  /// The app at home, the panels closed.
  Future<void> home(WidgetTester t) async {
    // a test that asked for its own size keeps it (2400x1800 is the untouched default)
    if (t.view.physicalSize == const Size(2400, 1800)) {
      t.view.physicalSize = const Size(411, 891);
    }
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    await container.read(sessionControllerProvider.future);
    t.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: sisTheme(brightness),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) => Scaffold(
              appBar: AppBar(
                actions: realEntry ? const [AdminEntryButton()] : null,
              ),
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('base-open'),
                  onPressed: () => showAdminPanels(ctx),
                  child: const Text('Base'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  /// Home, then the panels, then the Talk conversation.
  Future<void> open(WidgetTester t) async {
    await home(t);
    await enter(t);
  }

  /// From home into the Talk conversation; asks for the unlock.
  Future<void> enter(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('base-open')));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    // Not pumpAndSettle: a photo that is still loading never settles.
    await go(t);
    expect(find.byKey(const ValueKey('admin-talk-input')), findsOneWidget);
  }

  Future<void> go(WidgetTester t, [int n = 20]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// The app goes to the background and [d] passes; with [asleep] only the
  /// clock goes on, the phone runs no timer meanwhile.
  Future<void> away(WidgetTester t, Duration d, {bool asleep = false}) async {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    now = now.add(d);
    await t.pump(asleep ? Duration.zero : d);
  }

  /// The app is in front again.
  Future<void> back(WidgetTester t) async {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await go(t);
  }

  bool get unlocked => container.read(adminPanelsProvider).hasSnapshot;

  void emit(SessionState s) =>
      (container.read(sessionControllerProvider.notifier) as TalkSession).emit(
        s,
      );

  Future<void> tap(WidgetTester t, String key) async {
    if (key.startsWith('admin-mock-filter')) {
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.pump();
    }
    await t.tap(find.byKey(ValueKey(key)));
    await go(t);
  }

  Future<void> clip(WidgetTester t, String tile) async {
    await tap(t, 'admin-talk-attach');
    await tap(t, tile);
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(find.byKey(const ValueKey('admin-talk-input')), text);
    await t.pump();
  }

  String box(WidgetTester t) => t
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('admin-talk-input')),
          matching: find.byType(EditableText),
          matchRoot: true,
        ),
      )
      .controller
      .text;

  List<Map<String, Object?>> get fileMessages => [
    for (final m in repo.sent)
      if (m['fileId'] != null) Map<String, Object?>.from(m),
  ];

  List<AdminFileEntry> get entries => container.read(adminFilesProvider);

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    container.dispose();
  }
}
