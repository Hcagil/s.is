import 'dart:async';
import 'dart:developer' as dev;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/preview_viewer.dart';

/// Opens a received preview file (the real one is set in main.dart).
final previewOpenerProvider = Provider<PreviewOpener>(
  (ref) => throw UnimplementedError('previewOpenerProvider'),
);

/// The sandboxed web view for a preview address (the real one is set in main.dart).
final previewViewProvider = Provider<Widget Function(Uri entryUri)>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// Opens the preview of file entry [entryId] full screen.
Future<void> showAdminPreview(BuildContext context, String entryId) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => AdminPreviewPage(entryId: entryId),
      ),
    );

class AdminPreviewPage extends ConsumerStatefulWidget {
  const AdminPreviewPage({super.key, required this.entryId});

  final String entryId;

  @override
  ConsumerState<AdminPreviewPage> createState() => _AdminPreviewPageState();
}

class _AdminPreviewPageState extends ConsumerState<AdminPreviewPage>
    with WidgetsBindingObserver {
  PreviewHandle? _handle;
  bool _error = false;
  bool _closing = false;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final entry = ref
        .read(adminFilesProvider)
        .where((e) => e.id == widget.entryId)
        .firstOrNull;
    if (entry == null ||
        !entry.opensPreview ||
        ref.read(adminPanelsProvider).gate != AdminGate.ready) {
      _error = true;
    } else {
      unawaited(_start(entry.localPath!));
    }
  }

  Future<void> _start(String path) async {
    try {
      final h = await ref.read(previewOpenerProvider)(path);
      if (!mounted || _closing) {
        await h.close();
        return;
      }
      _handle = h;
      unawaited(h.failed.then((_) => _close()));
      setState(() {});
    } catch (e) {
      dev.log('preview open failed: ${e.runtimeType}', name: 'sis.preview');
      if (mounted) setState(() => _error = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_close(immediate: true));
    }
  }

  /// Closes the preview. [immediate] (app going to the background, no frames
  /// run) closes the handle at once; otherwise the web view leaves the tree
  /// one frame first.
  Future<void> _close({bool immediate = false}) async {
    if (!mounted) return;
    if (!_closing) {
      _closing = true;
      setState(() {});
    }
    final state = WidgetsBinding.instance.lifecycleState;
    final framesRun =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    final h = _handle;
    if (framesRun && !immediate) {
      await WidgetsBinding.instance.endOfFrame;
    }
    final closing = h ?? _handle;
    _handle = null;
    try {
      await closing?.close();
    } catch (e) {
      dev.log('preview close failed: ${e.runtimeType}', name: 'sis.preview');
    }
    if (mounted && !_popped) {
      _popped = true;
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _handle?.close().catchError((Object e) {
      dev.log('preview close failed: ${e.runtimeType}', name: 'sis.preview');
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(adminPanelsProvider.select((s) => s.gate), (_, g) {
      if (g != AdminGate.ready) unawaited(_close(immediate: true));
    });
    final l = AppLocalizations.of(context);
    final Widget body;
    if (_closing || (_handle == null && !_error)) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l.adminPreviewError, textAlign: TextAlign.center),
        ),
      );
    } else {
      body = ref.read(previewViewProvider)(_handle!.entryUri);
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: Scaffold(
        backgroundColor: SisBrand.of(context).background,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 120,
          leading: TextButton(
            onPressed: () => unawaited(_close()),
            child: Text(l.adminPreviewClose),
          ),
          title: Text(l.adminPreviewTitle),
        ),
        body: body,
      ),
    );
  }
}
