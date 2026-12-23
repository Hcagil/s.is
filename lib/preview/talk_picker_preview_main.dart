// Web preview: the real Admin Talk conversation with the chat's attach card and pickers; fake data only.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../core/failure.dart';
import '../features/admin_panels/application/admin_files_controller.dart';
import '../features/admin_panels/application/admin_panels_controller.dart';
import '../features/admin_panels/application/admin_panels_state.dart';
import '../features/admin_panels/domain/admin_item.dart';
import '../features/admin_panels/domain/admin_snapshot.dart';
import '../features/admin_panels/presentation/admin_conversation_view.dart';
import '../features/admin_panels/presentation/admin_file_bubble.dart'
    show previewPhotos;
import '../features/admin_panels/presentation/admin_photo_viewer.dart';
import '../features/chat/data/ui_photo_crop_renderer.dart';
import '../features/chat/application/chat_controllers.dart';
import '../l10n/app_localizations.dart';
import 'talk_picker_fakes_files.dart';
import 'talk_picker_fakes_photos.dart';

const double _textScale = 0.85;

class _FakeController extends AdminPanelsController {
  @override
  AdminPanelsState build() => AdminPanelsState(
    gate: AdminGate.ready,
    conn: AdminConn.connected,
    hasSnapshot: true,
    seen: const {},
    snapshot: AdminSnapshot.full(
      const <AdminItem>[
        AdminItem(
          id: 'dashboard',
          kind: 'dashboard',
          seq: 1,
          removed: false,
          fields: {'bridge_uid': '11111111-1111-4111-8111-111111111111'},
        ),
        AdminItem(
          id: 'c:c1',
          kind: 'talk',
          seq: 2,
          removed: false,
          fields: {
            'conv': true,
            'id': 'c1',
            'topic': 'Photo picker',
            'at': 1,
            'unread': false,
            'waiting': 0,
          },
        ),
        AdminItem(
          id: 'm:m1',
          kind: 'talk',
          seq: 3,
          removed: false,
          fields: {
            'id': 'm1',
            'at': 1,
            'from': 'manager',
            'text': 'Send me the new photos.',
            'conv': 'c1',
          },
        ),
      ],
      cursor: 3,
      truncated: false,
    ),
  );

  @override
  Future<void> open(String unlockReason) async {}

  @override
  void setForeground(bool on) {}

  @override
  void markSeen(String tab) {}

  @override
  Future<void> reconnect() async {}

  @override
  bool lock() => false;

  @override
  void holdForPicker(bool on) {}

  @override
  Future<Failure?> sendFilePointer(Map<String, Object?> pointer) async => null;

  @override
  Future<Failure?> sendTalk(String text, {String? conv}) async => null;
}

void main() => runApp(
  ProviderScope(
    overrides: [
      adminPanelsProvider.overrideWith(_FakeController.new),
      photoCropRendererProvider.overrideWithValue(const UiPhotoCropRenderer()),
      // The web has no files: the viewer gets the sent bytes.
      adminPhotoBytesProvider.overrideWith(
        (ref, path) async => previewPhotos[path]!,
      ),
      adminFilesProvider.overrideWith(PreviewFiles.new),
      adminFileTransferProvider.overrideWithValue(FakeAdminTransfer()),
      galleryProvider.overrideWithValue(FakeGallery()),
      externalPickerProvider.overrideWithValue(FakeExternalPicker()),
      videoGridEnabledProvider.overrideWithValue(true),
      videoGalleryProvider.overrideWithValue(FakeVideoGallery()),
      deviceVideosProvider.overrideWithValue(FakeDeviceVideos()),
      deviceFilesProvider.overrideWithValue(FakeDeviceFiles()),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      locale: const Locale('en'),
      theme: sisTheme(Brightness.dark).copyWith(
        platform: TargetPlatform.android,
        visualDensity: VisualDensity.standard,
      ),
      darkTheme: sisTheme(Brightness.dark).copyWith(
        platform: TargetPlatform.android,
        visualDensity: VisualDensity.standard,
      ),
      themeMode: ThemeMode.dark,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(_textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: AdminConversationView(
          conv: 'c1',
          topic: 'Photo picker',
          onBack: () {},
        ),
      ),
    ),
  ),
);
