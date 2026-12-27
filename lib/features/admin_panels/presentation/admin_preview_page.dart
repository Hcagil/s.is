import 'dart:async';
import 'dart:developer' as dev;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/loading.dart';
import '../../../app/new_theme.dart';
import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_mock_undo.dart';
import '../application/admin_mock_update.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_panels_state.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_mock_approval.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_plain_title.dart';
import '../domain/preview_viewer.dart';
import 'admin_conversation_view.dart';
import 'admin_design_preview.dart';
import 'admin_english.dart';
import 'admin_undo_bar.dart';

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
        builder: (_) =>
            adminEnglish(context, AdminPreviewPage(entryId: entryId)),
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
  Route<void>? _sheet;
  int? _mock;
  String? _notice;
  late String _entryId = widget.entryId;
  Timer? _noticeTimer;
  bool _approving = false;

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
      _mock = entry.mock;
      unawaited(_start(entry.localPath!));
    }
  }

  /// A newer version of this mock arrived: open it next to the old one; the
  /// old one is closed only when the new one is up, so a failure keeps the old
  /// version.
  Future<void> _reload(String entryId) async {
    final entry = ref
        .read(adminFilesProvider)
        .where((e) => e.id == entryId)
        .firstOrNull;
    if (entry == null || !entry.opensPreview) {
      _showNotice('failed');
      return;
    }
    try {
      final h = await ref.read(previewOpenerProvider)(entry.localPath!);
      if (!mounted || _closing) {
        await h.close();
        return;
      }
      _handle = h;
      _entryId = entryId;
      unawaited(h.failed.then((_) => _failed(h)));
      _showNotice('updated');
    } catch (e) {
      dev.log('preview reload failed: ${e.runtimeType}', name: 'sis.preview');
      _showNotice('failed');
    }
  }

  void _openChat() {
    final entry = ref
        .read(adminFilesProvider)
        .where((e) => e.id == _entryId)
        .firstOrNull;
    final conv = entry?.conv;
    if (entry == null || conv == null || entry.mock == null) return;
    final label = AppLocalizations.of(context)
        .adminMockLabel(adminMockNumber(entry.mock!));
    final title = AppLocalizations.of(context)
        .adminMockSheetTitle(adminPlainTitle(entry.mockName!), label);
    final top = MediaQuery.paddingOf(context).top;
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: sisNewTheme(MediaQuery.platformBrightnessOf(context))
            .bottomSheetTheme
            .backgroundColor,
        isScrollControlled: true,
        showDragHandle: false,
        builder: (ctx) {
          _sheet = ModalRoute.of(ctx) as Route<void>?;
          final keyboard = MediaQuery.viewInsetsOf(ctx).bottom;
          final free = MediaQuery.sizeOf(ctx).height - keyboard - top;
          // Phone on its side with the keyboard open: only what writing needs.
          final tight = keyboard > 0 && free < 220;
          // Material's drag handle, drawn here so that it can give way.
          final handle = Semantics(
            label: MaterialLocalizations.of(ctx).modalBarrierDismissLabel,
            container: true,
            button: true,
            onTap: () => Navigator.of(ctx).pop(),
            child: SizedBox(
              width: kMinInteractiveDimension,
              height: kMinInteractiveDimension,
              child: Center(
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          );
          return adminEnglish(
            context,
            Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!tight) handle,
                  Flexible(
                    child: SizedBox(
                      // Half the screen; higher with large letters, so that the
                      // message list does not get too low.
                      height: tight
                          ? free
                          : math.min(
                              MediaQuery.sizeOf(ctx).height * 0.9,
                              math.max(
                                MediaQuery.sizeOf(ctx).height * 0.5,
                                MediaQuery.textScalerOf(ctx).scale(260),
                              ),
                            ),
                      child: AdminConversationView(
                        conv: conv,
                        about: AdminMockAbout.fromEntry(entry),
                        topic: title,
                        onBack: () => Navigator.of(ctx).pop(),
                        // The notice belongs to the page under the mock.
                        showNotice: false,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ).whenComplete(() => _sheet = null),
    );
  }

  void _openTakeBack() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: sisNewTheme(MediaQuery.platformBrightnessOf(context))
            .bottomSheetTheme
            .backgroundColor,
        builder: (ctx) {
          _sheet = ModalRoute.of(ctx) as Route<void>?;
          return adminEnglish(
            context,
            SafeArea(
              child: ListTile(
                key: const ValueKey('admin-mock-take-back'),
                leading: const Icon(Icons.undo_rounded),
                title: Text(AppLocalizations.of(context).adminMockTakeBack),
                onTap: () {
                  Navigator.of(ctx).pop();
                  unawaited(
                    ref.read(adminMockUndoProvider.notifier).takeBack(_entryId),
                  );
                },
              ),
            ),
          );
        },
      ).whenComplete(() => _sheet = null),
    );
  }

  Future<void> _approve() async {
    final entry = ref
        .read(adminFilesProvider)
        .where((e) => e.id == _entryId)
        .firstOrNull;
    if (entry == null ||
        entry.conv == null ||
        entry.mock == null ||
        _approving ||
        adminMockSuperseded(ref.read(adminFilesProvider), entry)) {
      return;
    }
    final panels = ref.read(adminPanelsProvider.notifier);
    final files = ref.read(adminFilesProvider.notifier);
    final id = entry.id;
    final undo = ref.read(adminMockUndoProvider.notifier);
    if (!undo.startApprove(id)) return;
    _approving = true;
    try {
      final answerId = panels.newAnswerId();
      final line = adminMockApprovalText(entry.mock!, entry.version);
      final f = await panels.sendTalk(
        line,
        conv: entry.conv,
        answerId: answerId,
      );
      if (f == null && panels.talkWaits(line, entry.conv)) {
        // Not Approved before the computer has it: the chat shows it waiting.
        if (mounted && !_closing) await _close();
      } else if (f == null) {
        // _approving stays true: one approval, one close.
        await files.markApproved(id, approvalId: answerId);
        if (mounted && !_closing) await _close();
        undo.approved(id);
      } else if (ref
          .read(adminPanelsProvider)
          .answers
          .any(
            (a) =>
                a.message['answer_id'] == answerId &&
                a.status == AdminAnswerStatus.notSent,
          )) {
        // Refused: the mock closes, its row says "Not sent" with Resend.
        if (mounted && !_closing) await _close();
      } else {
        _approving = false;
        _showNotice('approveFailed');
      }
    } finally {
      undo.endApprove(id);
    }
  }

  void _showNotice(String kind) {
    if (!mounted || _closing) return;
    _noticeTimer?.cancel();
    setState(() => _notice = kind);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  /// The server or the web view's renderer died: the mock closes and says so.
  Future<void> _failed(PreviewHandle handle) async {
    if (!mounted || _closing || !identical(handle, _handle)) return;
    if (handle is PreviewMarksHandle && handle.viewerCrashed) {
      showSisNotice(
        context,
        AppLocalizations.of(context).adminPreviewStopped,
        isError: true,
      );
    }
    await _close();
  }

  /// The mock's file entry is gone: close with the usual notice.
  Future<void> _gone() async {
    if (!mounted || _closing) return;
    showSisNotice(
      context,
      AppLocalizations.of(context).adminPreviewError,
      isError: true,
    );
    await _close();
  }

  Future<void> _start(String path) async {
    try {
      final h = await ref.read(previewOpenerProvider)(path);
      if (!mounted || _closing) {
        await h.close();
        return;
      }
      _handle = h;
      unawaited(h.failed.then((_) => _failed(h)));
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
      // The owner's own file picker is in front: the app is only paused for it.
      final panels = ref.read(adminPanelsProvider.notifier);
      if (panels.pickerOpen) {
        // Same as the panels screen: the lock waits for the picker to end.
        panels.lock();
        return;
      }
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
      final nav = Navigator.of(context);
      final route = ModalRoute.of(context);
      // The Talk sheet may be open above this page: drop it too.
      // No frames run in the background, so an animated pop would never end.
      final sheet = _sheet;
      if (sheet != null && sheet.isActive) nav.removeRoute(sheet);
      if (route != null && route.isActive) {
        nav.removeRoute(route);
      } else if (route == null) {
        nav.pop();
      }
      // Paint the removal even while frames are paused.
      WidgetsBinding.instance.scheduleForcedFrame();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _noticeTimer?.cancel();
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
    ref.listen(adminMockUpdateProvider, (_, e) {
      if (e == null || e.mock != _mock || _closing) return;
      if (e.kind == MockUpdateKind.updated && e.entryId != null) {
        unawaited(_reload(e.entryId!));
      } else {
        _showNotice('failed');
      }
    });
    final l = AppLocalizations.of(context);
    final hasConv = ref.watch(
      adminFilesProvider.select(
        (s) => s.where((e) => e.id == _entryId).firstOrNull?.conv != null,
      ),
    );
    final listed =
        ref.watch(
          adminPanelsProvider.select((s) => s.snapshot.dashboard?.mockApproved),
        ) ??
        const <int, int>{};
    final shipping =
        ref.watch(
          adminPanelsProvider.select((s) => s.snapshot.dashboard?.mockShipping),
        ) ??
        const <int, int>{};
    final approved = ref.watch(
      adminFilesProvider.select((s) {
        final e = s.where((e) => e.id == _entryId).firstOrNull;
        return e != null && adminMockIsApproved(e, listed, shipping);
      }),
    );
    final shippingNow = ref.watch(
      adminFilesProvider.select((s) {
        final e = s.where((e) => e.id == _entryId).firstOrNull;
        return e != null && adminMockIsShipping(e, shipping);
      }),
    );
    // A newer version is known: this one cannot be approved any more.
    final superseded = ref.watch(
      adminFilesProvider.select((s) {
        final e = s.where((e) => e.id == _entryId).firstOrNull;
        return e != null && adminMockSuperseded(s, e);
      }),
    );
    final newer = ref.watch(
      adminFilesProvider.select((s) {
        final e = s.where((e) => e.id == _entryId).firstOrNull;
        if (e == null) return null;
        AdminFileEntry? best;
        for (final o in s) {
          if (o.isMock &&
              o.mock == e.mock &&
              adminSentAfter(o, e) &&
              (best == null || adminSentAfter(o, best))) {
            best = o;
          }
        }
        return best;
      }),
    );
    final direct = ref.watch(
      adminPanelsProvider.select((s) => s.conn == AdminConn.direct),
    );
    final version = '${newer?.version ?? ''}';
    final Widget body;
    if (_closing || (_handle == null && !_error)) {
      body = const Align(
        alignment: Alignment.topCenter,
        child: SisProgressLine(),
      );
    } else if (_error) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l.adminPreviewError, textAlign: TextAlign.center),
        ),
      );
    } else {
      final handle = _handle!;
      body =
          handle is PreviewMarksHandle &&
              handle.subjects != null &&
              _mock != null
          ? AdminDesignPreview(
              key: ValueKey(handle.entryUri),
              handle: handle,
              entryId: _entryId,
              onGone: () => unawaited(_gone()),
            )
          : ref.read(previewViewProvider)(handle.entryUri);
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
            key: const ValueKey('admin-preview-close'),
            onPressed: () => unawaited(_close()),
            child: Text(l.adminPreviewClose),
          ),
          // Between two buttons: it shrinks only when it does not fit.
          title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(l.adminPreviewTitle),
          ),
          actions: [
            if (hasConv && _handle != null && !_closing)
              approved && !shippingNow
                  ? Semantics(
                      label: l.adminMockApprovedA11y,
                      button: true,
                      excludeSemantics: true,
                      onTap: _openTakeBack,
                      child: TextButton(
                        key: const ValueKey('admin-preview-approved-menu'),
                        onPressed: _openTakeBack,
                        child: Text(
                          l.adminMockApproved,
                          key: const ValueKey('admin-preview-approved'),
                          style: TextStyle(color: SisBrand.of(context).muted),
                        ),
                      ),
                    )
                  : approved
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Semantics(
                          label: l.adminMockApprovedA11y,
                          excludeSemantics: true,
                          child: Text(
                            l.adminMockApproved,
                            key: const ValueKey('admin-preview-approved'),
                            style: TextStyle(color: SisBrand.of(context).muted),
                          ),
                        ),
                      ),
                    )
                  : superseded
                  ? const SizedBox.shrink()
                  : Semantics(
                      label: l.adminMockApproveA11y,
                      button: true,
                      excludeSemantics: true,
                      child: TextButton(
                        key: const ValueKey('admin-preview-approve'),
                        onPressed: _approve,
                        child: Text(l.adminMockApprove),
                      ),
                    ),
            if (hasConv && _handle != null && !_closing)
              IconButton(
                key: const ValueKey('admin-preview-chat'),
                tooltip: l.adminMockTalk,
                icon: Icon(
                  Icons.chat_bubble_outline_rounded,
                  semanticLabel: l.adminMockTalkA11y,
                ),
                onPressed: _openChat,
              ),
          ],
        ),
        body: Column(
          children: [
            // Why there is no Approve button: a newer version is known.
            if (newer != null && !approved && hasConv)
              Container(
                key: const ValueKey('admin-preview-newer'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      newer.opensPreview
                          ? l.adminMockNewer(version)
                          : newer.gone
                          ? '${l.adminMockNewer(version)} ${l.adminMockFileGone}'
                          : newer.state == AdminFileState.receiving
                          ? '${l.adminMockNewer(version)} ${l.adminTalkFileDownloading}'
                          : newer.state == AdminFileState.failed && !direct
                          ? l.adminMockNewerWaits(version)
                          : newer.state == AdminFileState.failed
                          ? l.adminMockNewerFailed(version)
                          : newer.state == AdminFileState.expired
                          ? l.adminMockNewerExpired(version)
                          : l.adminMockNewer(version),
                    ),
                    if (newer.opensPreview)
                      OutlinedButton(
                        key: const ValueKey('admin-preview-open-newer'),
                        // The line's own colour: the accent is unreadable on it.
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                          side: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                          ),
                        ),
                        onPressed: () {
                          ref
                              .read(adminPanelsProvider.notifier)
                              .markMockSeen(adminMockMark(newer));
                          unawaited(_reload(newer.id));
                        },
                        child: Text(l.adminMockOpenNewer),
                      ),
                  ],
                ),
              ),
            if (_notice != null)
              Container(
                key: const ValueKey('admin-preview-notice'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Text(switch (_notice) {
                  'updated' => l.adminMockUpdated,
                  'approveFailed' => l.adminMockApproveNotSent,
                  _ => l.adminMockUpdateFailed,
                }),
              ),
            Expanded(child: body),
            const AdminUndoBar(),
          ],
        ),
      ),
    );
  }
}
