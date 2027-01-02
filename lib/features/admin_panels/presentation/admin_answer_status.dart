import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/notice.dart';
import '../../../l10n/app_localizations.dart';
import '../application/admin_panels_controller.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_out_record.dart';

class AdminAnswerStatusLine extends ConsumerStatefulWidget {
  const AdminAnswerStatusLine({
    super.key,
    required this.answer,
    this.underBubble = false,
    this.bare = false,
    this.padding,
    this.marksName,
  });

  /// A design subject: the line says its marks are sending or not sent.
  final String? marksName;

  /// Under the message's own bubble (right side): the bubble already shows the text.
  final bool underBubble;

  /// Without the talk message text above the status.
  final bool bare;

  /// Replaces the outer padding.
  final EdgeInsetsGeometry? padding;

  final AdminAnswer answer;

  @override
  ConsumerState<AdminAnswerStatusLine> createState() =>
      _AdminAnswerStatusLineState();
}

class _AdminAnswerStatusLineState extends ConsumerState<AdminAnswerStatusLine> {
  bool _busy = false;

  Future<void> _retry(bool asNew) async {
    setState(() => _busy = true);
    final f = await ref
        .read(adminPanelsProvider.notifier)
        .retryAnswer(widget.answer, asNewConversation: asNew);
    if (!mounted) return;
    setState(() => _busy = false);
    if (f != null) {
      showSisNotice(
        context,
        AppLocalizations.of(context).adminSendFailed,
        isError: true,
      );
    }
  }

  String _reason(AppLocalizations l, AdminAnswerCode? code) => switch (code) {
    AdminAnswerCode.convMissing => l.adminReasonConvMissing,
    AdminAnswerCode.notOpen => l.adminReasonNotOpen,
    AdminAnswerCode.deskOnly => l.adminReasonDeskOnly,
    AdminAnswerCode.unknownItem => l.adminReasonUnknownItem,
    AdminAnswerCode.badConv => l.adminReasonBadConv,
    AdminAnswerCode.badRequest || null => l.adminReasonGeneric,
  };

  bool _tooOld(AdminAnswer a) =>
      ref.read(adminClockProvider)().difference(a.sentAt) > adminOutKeep;

  static final _flush = TextButton.styleFrom(
    padding: EdgeInsets.zero,
    minimumSize: const Size(48, 40),
  );

  Widget _retryButtons(AppLocalizations l) {
    final answer = widget.answer;
    return Wrap(
      alignment: widget.underBubble ? WrapAlignment.end : WrapAlignment.start,
      spacing: 24,
      children: [
        TextButton(
          key: const ValueKey('admin-answer-retry'),
          style: _flush,
          onPressed: _busy ? null : () => _retry(false),
          child: Text(l.adminAnswerRetry),
        ),
        if (answer.kind == 'talk' &&
            answer.code == AdminAnswerCode.convMissing &&
            answer.conv != null)
          TextButton(
            key: const ValueKey('admin-answer-new-conv'),
            style: _flush,
            onPressed: _busy ? null : () => _retry(true),
            child: Text(l.adminAnswerNewConversation),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final answer = widget.answer;
    if (answer.status == AdminAnswerStatus.sent) {
      return const SizedBox.shrink();
    }
    final l = AppLocalizations.of(context);
    final mutedStyle = Theme.of(context).textTheme.bodySmall;

    final first = answer.kind == 'talk' && !widget.underBubble && !widget.bare
        ? '${answer.message['text']}'.trim().split('\n').first
        : null;

    final List<Widget> body = switch (answer.status) {
      AdminAnswerStatus.sent => const <Widget>[],
      AdminAnswerStatus.sending => [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            widget.marksName == null
                ? l.adminAnswerSending
                : l.adminMarksSending(widget.marksName!),
            style: mutedStyle,
          ),
        ),
      ],
      AdminAnswerStatus.notSentYet => [
        Text(l.adminAnswerNotSentYet, style: mutedStyle),
        _retryButtons(l),
      ],
      AdminAnswerStatus.notSent => [
        Text(
          widget.marksName == null
              ? l.adminAnswerNotSent
              : l.adminMarksNotSent(widget.marksName!),
          style: mutedStyle,
        ),
        Text(switch (answer.refusal) {
          AdminRefusal.server => l.failServer,
          AdminRefusal.denied => l.failDenied,
          // Kept past its time: the phone gave up, not the computer.
          null when answer.upSeq == 0 && _tooOld(answer) => l.adminReasonTooOld,
          null => _reason(l, answer.code),
        }, style: mutedStyle),
        _retryButtons(l),
      ],
    };

    return Padding(
      padding:
          widget.padding ??
          (widget.underBubble
              ? const EdgeInsets.only(bottom: 8)
              : const EdgeInsets.fromLTRB(16, 0, 16, 8)),
      child: Column(
        key: const ValueKey('admin-answer-status'),
        crossAxisAlignment: widget.underBubble
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (first != null)
            Text(first, maxLines: 1, overflow: TextOverflow.ellipsis),
          ...body,
        ],
      ),
    );
  }
}

/// One status line for each unconfirmed message, the newest in view.
class AdminUnconfirmedTalk extends StatelessWidget {
  const AdminUnconfirmedTalk({super.key, required this.answers});

  final List<AdminAnswer> answers;

  @override
  Widget build(BuildContext context) {
    if (answers.isEmpty) return const SizedBox.shrink();
    final view = View.of(context);
    final height =
        MediaQuery.sizeOf(context).height -
        view.viewInsets.bottom / view.devicePixelRatio;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height * 0.25),
      child: SingleChildScrollView(
        reverse: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final a in answers)
              AdminAnswerStatusLine(
                key: ValueKey(
                  'admin-answer-line-${a.epoch}-${a.upSeq}-${a.message['answer_id']}',
                ),
                answer: a,
              ),
          ],
        ),
      ),
    );
  }
}
