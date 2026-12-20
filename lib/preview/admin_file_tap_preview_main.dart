import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../core/failure.dart';
import '../features/admin_panels/application/admin_files_controller.dart';
import '../features/admin_panels/application/admin_mock_update.dart';
import '../features/admin_panels/application/admin_panels_controller.dart';
import '../features/admin_panels/application/admin_panels_state.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/presentation/admin_conversation_view.dart';
import '../features/admin_panels/presentation/admin_preview_page.dart';
import '../features/chat/application/chat_controllers.dart';
import '../l10n/app_localizations.dart';
import 'admin_file_tap_data.dart';
import 'admin_file_tap_fakes.dart';

/// Switch that makes the preview's fake send fail when on.
final ValueNotifier<bool> _sendFails = ValueNotifier(false);

/// Fake Admin Talk controller that serves sample data and records sent text.
class _FakeController extends AdminPanelsController {
  final List<String> _owner = [];

  @override
  AdminPanelsState build() => AdminPanelsState(
    gate: AdminGate.ready,
    conn: AdminConn.connected,
    hasSnapshot: true,
    seen: const {},
    snapshot: previewSnapshot(const []),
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
  Future<Failure?> sendTalk(String text, {String? conv}) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_sendFails.value) return const NetworkFailure('Send failed');
    _owner.add(text);
    state = state.copyWith(snapshot: previewSnapshot(List.of(_owner)));
    return null;
  }
}

/// Preview entry point: seeds sample files, then runs the real Admin Talk widgets.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = MemoryAdminFileStore();
  await store.save(previewEntries(DateTime.now()));
  runApp(
    ProviderScope(
      overrides: [
        adminPanelsProvider.overrideWith(_FakeController.new),
        adminFileStoreProvider.overrideWithValue(store),
        adminFileTransferProvider.overrideWithValue(PreviewTransfer()),
        adminFileActionsProvider.overrideWithValue(PreviewActions()),
        deviceFilesProvider.overrideWithValue(PreviewDeviceFiles()),
        previewOpenerProvider.overrideWithValue(previewOpener),
        previewViewProvider.overrideWithValue(previewMockView),
      ],
      child: MaterialApp(
        navigatorKey: previewNavKey,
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
              .copyWith(textScaler: const TextScaler.linear(0.85)),
          child: child!,
        ),
        home: const _Home(),
      ),
    ),
  );
}

/// Preview home: buttons that open the mock viewer and a send-failure switch above the real conversation view.
class _Home extends ConsumerWidget {
  const _Home();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => showAdminPreview(context, 'm12v3'),
                    child: const Text('Open Mock 12, version 3'),
                  ),
                  OutlinedButton(
                    onPressed: () => showAdminPreview(context, 'm13'),
                    child: const Text('Open Mock 13 (no version)'),
                  ),
                  OutlinedButton(
                    onPressed: () => showAdminPreview(context, 'm14v2'),
                    child: const Text('Open Mock 14 (approved)'),
                  ),
                  OutlinedButton(
                    onPressed: () => ref
                        .read(adminMockUpdateProvider.notifier)
                        .emit(
                          MockUpdateEvent(
                            12,
                            MockUpdateKind.updated,
                            'f-m12v4',
                          ),
                        ),
                    child: const Text('Newer version of Mock 12 arrives'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  const Text('Sending fails'),
                  ValueListenableBuilder<bool>(
                    valueListenable: _sendFails,
                    builder: (context, value, _) => Switch(
                      value: value,
                      onChanged: (v) => _sendFails.value = v,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: AdminConversationView(
                conv: 'c-1',
                topic: 'Files and mocks',
                onBack: () {},
              ),
            ),
          ],
        ),
      ),
    );
  }
}
