import 'package:flutter/material.dart';

import '../../../app/panel_look.dart';
import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_answer.dart';
import '../domain/admin_models.dart';
import '../domain/admin_plain_title.dart';
import 'admin_number.dart';
import 'admin_talk_time.dart';
import 'admin_answer_area.dart';
import 'admin_answer_status.dart';
import 'admin_block.dart';

/// The number and text of a question, as the question page draws them.
class AdminQuestionHead extends StatelessWidget {
  const AdminQuestionHead({
    super.key,
    required this.id,
    required this.text,
    this.at = 0,
  });

  final String id;
  final String text;

  /// Seconds since the epoch; 0 = unknown.
  final int at;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (adminQuestionTime(AppLocalizations.of(context), at, DateTime.now())
            case final time?)
          Text(
            time,
            key: ValueKey('admin-question-head-time-$id'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        Theme(
          data: Theme.of(context).copyWith(
            textTheme: Theme.of(context).textTheme
                .copyWith(bodyMedium: Theme.of(context).textTheme.titleLarge),
          ),
          child: SisMarkdown(text),
        ),
        const SizedBox(height: 4),
        AdminNumber(id),
      ],
    );
  }
}

/// The "Talk: name" line of a question; grey when [onOpenConv] is null.
class AdminQuestionTalkLine extends StatelessWidget {
  const AdminQuestionTalkLine({
    super.key,
    required this.id,
    required this.conv,
    this.convTitle,
    this.onOpenConv,
  });

  final String id;
  final String conv;
  final String? convTitle;
  final VoidCallback? onOpenConv;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    return InkWell(
      key: ValueKey('admin-question-conv-$id'),
      onTap: onOpenConv,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                convTitle == null
                    ? l.adminQuestionTalkDeleted
                    : '${l.adminTalk}: ${adminPlainTitle(convTitle!)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: onOpenConv != null ? t.brand : t.muted,
                  decoration: onOpenConv != null
                      ? TextDecoration.underline
                      : null,
                ),
              ),
            ),
            if (onOpenConv != null) Icon(Icons.chevron_right, color: t.brand),
          ],
        ),
      ),
    );
  }
}

class AdminQuestionPage extends StatelessWidget {
  const AdminQuestionPage({
    super.key,
    required this.question,
    required this.selected,
    required this.saved,
    required this.controller,
    required this.onSelected,
    required this.onTextChanged,
    required this.onAdvance,
    required this.onSave,
    this.onTalk,
    this.onOpenConv,
    this.convTitle,
    this.sent,
  });

  final AdminQuestion question;
  final int selected;
  final bool saved;
  final TextEditingController controller;
  final ValueChanged<int> onSelected;
  final VoidCallback onTextChanged;
  final VoidCallback onAdvance;
  final VoidCallback onSave;

  /// "Talk in the Box": shown only when set (manager questions).
  final VoidCallback? onTalk;

  /// The title of the conversation the question came from; null when that conversation is not on the phone (the line is then grey and cannot be tapped).
  final String? convTitle;
  final VoidCallback? onOpenConv;

  /// The last answer sent from this phone for this question.
  final AdminAnswer? sent;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AdminQuestionHead(
                  id: question.id,
                  text: question.text,
                  at: question.at,
                ),
                if (onTalk != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: ValueKey('admin-question-talk-${question.id}'),
                      onPressed: onTalk,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                      label: Text(l.adminTalkAbout),
                    ),
                  ),
                if (question.conv != null)
                  AdminQuestionTalkLine(
                    id: question.id,
                    conv: question.conv!,
                    convTitle: convTitle,
                    onOpenConv: onOpenConv,
                  ),
                if (question.ctx.isNotEmpty)
                  PanelGroup(
                    raised: false,
                    child: AdminBlock(
                      heading: l.adminQuestionWhy,
                      child: SisMarkdown(question.ctx),
                    ),
                  ),
                const SizedBox(height: 16),
                AdminAnswerOptions(
                  question: question,
                  selected: selected,
                  controller: controller,
                  onSelected: onSelected,
                  onTextChanged: onTextChanged,
                  onAdvance: onAdvance,
                  saved: saved,
                ),
                if (sent case final a?
                    when a.status == AdminAnswerStatus.notSent ||
                        a.status == AdminAnswerStatus.notSentYet)
                  AdminAnswerStatusLine(
                    key: ValueKey('admin-question-page-status-${question.id}'),
                    answer: a,
                    padding: const EdgeInsets.only(top: 8),
                  ),
              ],
            ),
          ),
        ),
        AdminAnswerSave(
          question: question,
          selected: selected,
          controller: controller,
          saved: saved,
          onAdvance: onAdvance,
          onSave: onSave,
        ),
      ],
    );
  }
}
