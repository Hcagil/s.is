import 'package:flutter/material.dart';

import '../../../app/sis_markdown.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';
import 'admin_talk_time.dart';
import 'admin_answer_area.dart';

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
    final t = SisBrand.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(id, style: TextStyle(color: t.muted, fontSize: 12)),
        if (adminQuestionTime(AppLocalizations.of(context), at, DateTime.now())
            case final time?)
          Text(
            time,
            key: ValueKey('admin-question-head-time-$id'),
            style: TextStyle(color: t.muted, fontSize: 12),
          ),
        const SizedBox(height: 8),
        Theme(
          data: Theme.of(context).copyWith(
            textTheme: Theme.of(context).textTheme.copyWith(
              bodyMedium: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 18,
                height: 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          child: SisMarkdown(text),
        ),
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
                    : '${l.adminTalk}: $convTitle',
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
            if (onOpenConv != null)
              Icon(Icons.chevron_right, size: 18, color: t.brand),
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

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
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
                    child: TextButton(
                      key: ValueKey('admin-question-talk-${question.id}'),
                      onPressed: onTalk,
                      child: Text(l.adminQuestionTalkInBox),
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
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: t.surface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.adminQuestionWhy,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        SisMarkdown(question.ctx, color: t.muted),
                      ],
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
