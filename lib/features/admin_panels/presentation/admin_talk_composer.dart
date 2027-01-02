import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/grey_option.dart';
import '../../../app/notice.dart';
import '../../../app/theme.dart';
import '../../../app/writing_box.dart';
import '../../../core/failure.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/domain/attachment.dart';
import '../../chat/domain/file_attachment.dart';
import '../../chat/domain/video.dart';
import '../../chat/presentation/attachment_sheet.dart';
import '../../chat/presentation/video_grid_page.dart';
import '../../chat/presentation/video_review_page.dart';
import '../application/admin_copies.dart';
import '../application/admin_drafts.dart';
import '../application/admin_files_controller.dart';
import '../application/admin_panels_controller.dart';
import '../application/admin_talk_sending.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_plain_title.dart';
import 'admin_cut_name.dart';

class AdminTalkComposer extends ConsumerStatefulWidget {
  const AdminTalkComposer({
    super.key,
    this.conv,
    this.title,
    this.about,
    this.compact = false,
    this.showChip = true,
  });

  /// Very little height: the box stays one line.
  final bool compact;

  /// False hides the chip only: the message still carries the mock.
  final bool showChip;
  final String? conv;

  /// The name of [conv], as its header shows it.
  final String? title;

  /// The mock this box is about (opened from a mock), or null.
  final AdminMockAbout? about;

  @override
  ConsumerState<AdminTalkComposer> createState() => _AdminTalkComposerState();
}

class _AdminTalkComposerState extends ConsumerState<AdminTalkComposer> {
  bool _aboutRemoved = false;
  AdminMockAbout? get _about => _aboutRemoved ? null : widget.about;

  final _c = TextEditingController();
  late final _drafts = ref.read(adminDraftsProvider);
  late final _key = adminTalkDraftKey(widget.conv);
  final _focus = FocusNode();
  final _attachKey = GlobalKey();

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

  bool _covered = false;

  String _aboutText(AppLocalizations l, AdminMockAbout a) => a.version == null
      ? l.adminTalkAboutChipNoVersion(
          l.adminMockLabel(adminMockNumber(a.mock)),
          adminPlainTitle(a.name),
        )
      : l.adminTalkAboutChip(
          l.adminMockLabel(adminMockNumber(a.mock)),
          adminPlainTitle(a.name),
          a.version!,
        );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !(ModalRoute.of(context)?.isCurrent ?? true);
    // A page above may have changed the draft: read it again when it closes.
    if (_covered && !covered && ref.read(adminPanelsProvider).hasSnapshot) {
      final before = _c.text;
      unawaited(
        _drafts.read(_key).then((t) {
          if (!mounted || _c.text != before || t == before) return;
          // The cursor goes to the end of the draft.
          _c.value = TextEditingValue(
            text: t,
            selection: TextSelection.collapsed(offset: t.length),
          );
        }),
      );
    }
    _covered = covered;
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
    // The snapshot was dropped (new link, lock): what is typed in the box goes,
    // also when the box itself stays.
    ref.listen(adminPanelsProvider.select((s) => s.hasSnapshot), (was, now) {
      if (was == true && !now) _c.clear();
    });
    final l = AppLocalizations.of(context);
    final t = SisBrand.of(context);
    // An old desk (no bridge uid) cannot take files: the object would wait for the sweep.
    final hasBridge = ref.watch(
      adminPanelsProvider.select(
        (s) => s.snapshot.dashboard?.bridgeUid != null,
      ),
    );
    // The chip's 48 px tap area reaches down to the box: no gap of its own then.
    final chip = _about != null && widget.showChip;
    // Grey: Talk has no voice messages yet. It gives way to written text and
    // to very large letters.
    final large = MediaQuery.textScalerOf(context).scale(10) > 13.9;
    final mic = GreyOption(
      name: 'talk-voice',
      label: l.voiceButtonVoice,
      child: IconButton(
        icon: const Icon(Icons.mic_none_rounded),
        onPressed: () {},
      ),
    );
    final box = SisWritingBox(
      // Under the chip the field keeps off the line; the height stays.
      topGap: chip ? 3 : (widget.compact ? 4 : 8),
      bottomGap: (widget.compact ? 4 : 8) - (chip ? 3 : 0),
      attach: KeyedSubtree(
        key: _attachKey,
        child: IconButton(
          key: const ValueKey('admin-talk-attach'),
          icon: const Icon(Icons.attach_file_rounded),
          tooltip: l.adminTalkAttach,
          onPressed: sending || !hasBridge ? null : _attach,
        ),
      ),
      field: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _c,
        builder: (context, value, _) => TextField(
          key: const ValueKey('admin-talk-input'),
          controller: _c,
          focusNode: _focus,
          onChanged: (t) => unawaited(_drafts.write(_key, t)),
          inputFormatters: [LengthLimitingTextInputFormatter(adminDraftMax)],
          minLines: 1,
          maxLines: widget.compact ? 1 : 5,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          textCapitalization: TextCapitalization.sentences,
          decoration: SisWritingBox.fieldDecoration(
            hint: l.adminTalkHint,
            compact: widget.compact,
            suffix: value.text.isEmpty && !large ? mic : null,
          ),
        ),
      ),
      send: IconButton.filled(
        key: const ValueKey('admin-talk-send'),
        icon: const Icon(Icons.arrow_upward_rounded),
        tooltip: l.commonSend,
        onPressed: sending ? null : _send,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_about case final a? when widget.showChip)
          Material(
            color: Colors.transparent,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                // The chip's own remove button is 32 x 32: a 48 x 48 one lies over it.
                child: Stack(
                  alignment: Alignment.centerRight,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Align(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Semantics(
                          container: true,
                          label: _aboutText(l, a),
                          child: ExcludeSemantics(
                            child: InputChip(
                              key: const ValueKey('admin-talk-about'),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                              label: AdminCutName(
                                _aboutText(l, a),
                                name: adminPlainTitle(a.name),
                                numberStyle: Theme.of(context)
                                    .textTheme
                                    .bodySmall,
                              ),
                              onDeleted: () =>
                                  setState(() => _aboutRemoved = true),
                              deleteButtonTooltipMessage: '',
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 0,
                      width: 48,
                      height: 48,
                      child: Tooltip(
                        message: l.adminTalkAboutRemove(
                          adminPlainTitle(a.name),
                        ),
                        excludeFromSemantics: true,
                        child: Semantics(
                          container: true,
                          button: true,
                          label: l.adminTalkAboutRemove(
                            adminPlainTitle(a.name),
                          ),
                          onTap: () => setState(() => _aboutRemoved = true),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            excludeFromSemantics: true,
                            onTap: () => setState(() => _aboutRemoved = true),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        // The writing box lets the glass show through.
        Theme(
          data: Theme.of(context).copyWith(
            extensions: [
              ...Theme.of(context).extensions.values,
              t.copyWith(surface: Colors.transparent, muted: t.text),
            ],
          ),
          child: box,
        ),
      ],
    );
  }

  Future<void> _attach() async {
    final box = _attachKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final choice = await showAttachMenu(
      context,
      anchor: anchor,
      mediaOnly: true,
    );
    if (!mounted) return;
    switch (choice) {
      case 'photo':
        await _photos();
      case 'video':
        await _videos();
      case 'file':
        await _files();
    }
  }

  /// Asked now, answered later: true once any wipe ran since (sign-out, not the
  /// owner any more, link changed).
  bool Function() _wipeWatch(
    AdminPanelsController panels,
    AdminFilesController files,
  ) {
    final owner = panels.wipeCount;
    final all = files.wipes;
    return () => panels.wipeCount != owner || files.wipes != all;
  }

  /// Picks files and sends each one (the file row in the conversation shows progress, failure and retry; a file over 25 MB is refused by the controller before any upload).
  Future<void> _files() async {
    // Read before the await: the send must not depend on this widget living on.
    final files = ref.read(adminFilesProvider.notifier);
    final panels = ref.read(adminPanelsProvider.notifier);
    final presses = ref.read(adminSendPressProvider.notifier);
    final conv = widget.conv;
    final about = _about;
    final wiped = _wipeWatch(panels, files);
    panels.holdForPicker(true);
    final FilePick pick;
    try {
      pick = await ref
          .read(adminDeviceFilesProvider)
          .pick()
          .whenComplete(() => panels.holdForPicker(false));
    } catch (e) {
      // Error type only, never the message; no user-visible text.
      log('admin file pick failed: ${e.runtimeType}', name: 'sis.adminFiles');
      return;
    }
    // A wipe ran while the picker was open: the file is dropped, and the copy
    // made of it goes.
    if (wiped()) {
      await files.dropPicked(pick.files);
      return;
    }
    var tooBig = pick.tooBig;
    if (pick.files.any((f) => f.size <= adminFileMaxBytes)) presses.press(conv);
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
          about: about,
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

  /// The chat's photo grid; each ticked photo goes out as its own Talk message in tick order, the caption with the first.
  Future<void> _photos() async {
    final files = ref.read(adminFilesProvider.notifier);
    final panels = ref.read(adminPanelsProvider.notifier);
    final presses = ref.read(adminSendPressProvider.notifier);
    final conv = widget.conv;
    final about = _about;
    // Fixed now, with [conv]: the line names where this send goes.
    final l = AppLocalizations.of(context);
    final name = widget.title;
    final to = conv == null
        ? l.adminSendToNew
        : name == null || name.isEmpty
        ? null
        : l.adminSendTo(name);
    // The panels' side note size; the colour stays the picker's own.
    final side = Theme.of(context).textTheme.bodySmall;
    final toStyle = TextStyle(
      fontSize: side?.fontSize,
      fontWeight: side?.fontWeight,
      height: side?.height,
      letterSpacing: side?.letterSpacing,
    );
    final wiped = _wipeWatch(panels, files);
    final textAtSend = _c.text;
    final lockedAt = panels.lockCount;
    final drafts = _drafts;
    final key = _key;
    // What is typed under a photo, kept if the panels lock meanwhile.
    var typed = '';
    _focus.unfocus();
    panels.holdForPicker(true);
    final ({List<PickedImage> images, int dropped, String caption}) picked;
    var gone = false;
    try {
      picked = await showAttachmentSheet(
        context,
        caption: _c.text,
        captionMax: adminDraftMax,
        onCaption: (t) => typed = t,
        to: to,
        toStyle: toStyle,
      );
      // Asked before the hold ends: a lock made by ending it keeps the pick.
      gone = panels.lockedSince(lockedAt);
    } finally {
      panels.holdForPicker(false);
    }
    if (wiped()) return;
    if (gone) {
      // Locked meanwhile: nothing is sent, what was typed stays as the draft.
      final box = textAtSend.trim();
      final caption = typed.trim();
      // The caption takes the place of the text that filled it; emptied: the box stays.
      if (caption.isEmpty || caption == box) return;
      unawaited(drafts.keep(key, caption));
      if (mounted) _c.text = caption;
      return;
    }
    if (picked.images.isEmpty) return;
    presses.press(conv);
    final caption = picked.caption.trim();
    var allSent = true;
    // The caption goes with the first photo whose copy is written; box and draft keep the text until then.
    var copied = false;
    var unopened = false;
    for (var i = 0; i < picked.images.length; i++) {
      if (wiped()) return;
      var written = false;
      final failure = await files.sendImage(
        picked.images[i],
        tag: '$i',
        conv: conv,
        caption: !copied && caption.isNotEmpty ? caption : null,
        about: about,
        onCopied: () {
          written = true;
          if (copied) return;
          copied = true;
          if (textAtSend.trim().isNotEmpty) {
            unawaited(_drafts.remove(_key, ifText: textAtSend.trim()));
          }
          if (mounted && _c.text == textAtSend) _c.clear();
        },
      );
      if (failure != null) allSent = false;
      if (!written) unopened = true;
    }
    if (unopened && mounted && !wiped()) {
      showSisNotice(
        context,
        AppLocalizations.of(context).attachOpenFailedSome,
        isError: true,
      );
    }
    if (picked.dropped > 0 && allSent && mounted && !wiped()) {
      showSisNotice(
        context,
        AppLocalizations.of(context).composerPhotoLimit,
        isError: false,
      );
    }
  }

  /// The chat's video picker and review page; each chosen video is shrunk like in the chat, then sent as one Talk message (still over 25 MB: not sent).
  Future<void> _videos() async {
    final device = ref.read(adminDeviceVideosProvider);
    final files = ref.read(adminFilesProvider.notifier);
    final panels = ref.read(adminPanelsProvider.notifier);
    final presses = ref.read(adminSendPressProvider.notifier);
    final conv = widget.conv;
    final about = _about;
    final wiped = _wipeWatch(panels, files);
    final lockedAt = panels.lockCount;
    var viaGrid = false;
    var pick = const VideoPick();
    List<VideoSource> chosen = [];
    panels.holdForPicker(true);
    try {
      if (ref.read(videoGridEnabledProvider)) {
        final grid = await showVideoGrid(
          context,
          gallery: ref.read(adminVideoGalleryProvider),
        );
        if (!mounted || panels.lockedSince(lockedAt)) {
          if (grid != null && !grid.phonePicker) {
            for (final video in grid.pick.videos) {
              await device.discard(video);
            }
          }
          return;
        }
        if (grid == null) return;
        if (!grid.phonePicker) {
          pick = grid.pick;
          viaGrid = true;
        }
      }
      if (!viaGrid) pick = await device.pick();
      if (!mounted || panels.lockedSince(lockedAt)) {
        for (final video in pick.videos) {
          await device.discard(video);
        }
        return;
      }
      if (pick.tooLong > 0) {
        showSisNotice(
          context,
          AppLocalizations.of(context).videoTooLong(pick.tooLong),
          isError: true,
        );
      }
      if (pick.failed > 0) {
        showSisNotice(
          context,
          AppLocalizations.of(context).videoPickFailed(pick.failed),
          isError: true,
        );
      }
      if (pick.videos.isEmpty) return;
      chosen = viaGrid
          ? pick.videos
          : await showVideoReview(context, pick.videos) ?? const [];
      for (final video in pick.videos) {
        if (!chosen.contains(video)) await device.discard(video);
      }
      if (!mounted || panels.lockedSince(lockedAt)) {
        for (final video in chosen) {
          await device.discard(video);
        }
        return;
      }
    } finally {
      panels.holdForPicker(false);
    }
    if (wiped()) {
      for (final video in chosen) {
        await device.discard(video);
      }
      return;
    }
    var tooBig = 0;
    if (chosen.isNotEmpty) presses.press(conv);
    files.videosWaiting(chosen.length);
    // Every row is stored at once: a killed app leaves no copy without a record.
    final ids = [
      for (final v in chosen) files.addVideo(v, conv: conv, about: about),
    ];
    for (final (i, video) in chosen.indexed) {
      files.videosWaiting(-1);
      if (wiped()) {
        await device.discard(video);
        continue;
      }
      final f = await files.sendVideo(video, conv: conv, id: ids[i]);
      if (f is VideoTooBigFailure) tooBig++;
    }
    if (tooBig > 0 && mounted && !wiped()) {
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
    ref.read(adminSendPressProvider.notifier).press(widget.conv);
    final sent = await ref
        .read(adminTalkSendingProvider.notifier)
        .send(text, conv: widget.conv, about: _about);
    if (!mounted || sent?.failure == null) return;
    showSisNotice(
      context,
      AppLocalizations.of(context).adminSendFailed,
      isError: true,
    );
  }
}
