import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/domain/file_attachment.dart';
import '../application/admin_drafts.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_talk_sending.dart';
import '../domain/admin_file_rules.dart';

class AdminTalkComposer extends ConsumerStatefulWidget {
  const AdminTalkComposer({super.key, this.conv});
  final String? conv;

  @override
  ConsumerState<AdminTalkComposer> createState() => _AdminTalkComposerState();
}

class _AdminTalkComposerState extends ConsumerState<AdminTalkComposer> {
  final _c = TextEditingController();
  late final _drafts = ref.read(adminDraftsProvider);
  late final _key = adminTalkDraftKey(widget.conv);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) unawaited(_drafts.flush());
    });
    unawaited(
      _drafts.read(_key).then((t) {
        if (mounted && _c.text.isEmpty) _c.text = t;
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_drafts.flush());
    _focus.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sending = ref.watch(
      adminTalkSendingProvider.select((s) => s.contains(_key)),
    );
    // The send may have been started by an earlier box of this conversation: a sent text leaves this one too.
    ref.listen(adminTalkSendingProvider.select((s) => s.contains(_key)), (
      was,
      now,
    ) {
      if (was != true || now) return;
      unawaited(
        _drafts.read(_key).then((t) {
          if (mounted && t.isEmpty) _c.clear();
        }),
      );
    });
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    // An old desk (no bridge uid) cannot take files: the object would wait for the sweep.
    final hasBridge = ref.watch(
      adminPanelsProvider.select(
        (s) => s.snapshot.dashboard?.bridgeUid != null,
      ),
    );
    return Material(
      color: t.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('admin-talk-attach'),
                icon: const Icon(Icons.attach_file_rounded),
                tooltip: l.adminTalkAttach,
                onPressed: sending || !hasBridge ? null : _attach,
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('admin-talk-input'),
                  controller: _c,
                  focusNode: _focus,
                  onChanged: (t) => unawaited(_drafts.write(_key, t)),
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(adminDraftMax),
                  ],
                  minLines: 1,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: l.adminTalkHint,
                    border: InputBorder.none,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('admin-talk-send'),
                icon: const Icon(Icons.send_rounded),
                tooltip: l.commonSend,
                onPressed: sending ? null : _send,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Picks files and sends each one (the file row in the conversation shows progress, failure and retry; a file over 25 MB is refused by the controller before any upload).
  Future<void> _attach() async {
    // Read before the await: the send must not depend on this widget living on.
    final files = ref.read(adminFilesProvider.notifier);
    final panels = ref.read(adminPanelsProvider.notifier);
    final conv = widget.conv;
    final wipedAt = panels.wipeCount;
    panels.holdForPicker(true);
    final FilePick pick;
    try {
      pick = await ref
          .read(deviceFilesProvider)
          .pick()
          .whenComplete(() => panels.holdForPicker(false));
    } catch (e) {
      // Error type only, never the message; no user-visible text.
      log('admin file pick failed: ${e.runtimeType}', name: 'sis.adminFiles');
      return;
    }
    // An owner wipe ran while the picker was open: the file is dropped.
    if (panels.wipeCount != wipedAt) return;
    var tooBig = pick.tooBig;
    for (final f in pick.files) {
      if (f.size > adminFileMaxBytes) {
        tooBig++;
        continue;
      }
      unawaited(
        files.send(
          path: f.path,
          name: f.name,
          mime: f.mime,
          size: f.size,
          conv: conv,
        ),
      );
    }
    if (tooBig > 0 && mounted) {
      showSisNotice(
        context,
        AppLocalizations.of(context).adminTalkFileTooBig(tooBig),
        isError: true,
      );
    }
  }

  Future<void> _send() async {
    final text = _c.text.trim();
    if (text.isEmpty) return;
    final sent = await ref
        .read(adminTalkSendingProvider.notifier)
        .send(text, conv: widget.conv);
    if (!mounted || sent?.failure == null) return;
    showSisNotice(
      context,
      AppLocalizations.of(context).adminSendFailed,
      isError: true,
    );
  }
}
