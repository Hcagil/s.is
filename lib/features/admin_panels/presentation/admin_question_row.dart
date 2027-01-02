import 'package:flutter/material.dart';

import '../../../app/panel_look.dart';
import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';
import '../domain/admin_plain_title.dart';
import 'admin_talk_time.dart';

class AdminQuestionRow extends StatelessWidget {
  const AdminQuestionRow({
    super.key,
    required this.question,
    required this.waiting,
    required this.onTap,
    this.answerText,
    this.onOpenConv,
    this.refused = false,
  });

  final AdminQuestion question;
  final bool waiting;
  final VoidCallback onTap;
  final String? answerText;
  final VoidCallback? onOpenConv;

  /// The computer refused the answer: the line below the row says so.
  final bool refused;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    final l = AppLocalizations.of(context);
    final conv = question.conv;
    final answer = answerText;
    final convKey = ValueKey('admin-question-conv-${question.id}');
    final savedKey = ValueKey('admin-question-saved-${question.id}');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: waiting ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: panelRowPadding,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      adminPlainTitle(question.text),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(color: waiting ? t.muted : t.text),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (answer != null && !waiting && !refused)
                          Text(
                            l.adminQuestionsNotSentYet,
                            key: ValueKey(
                              'admin-question-not-sent-${question.id}',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          )
                        else if (adminQuestionTime(
                              l,
                              question.at,
                              DateTime.now(),
                            )
                            case final time?)
                          Text(
                            time,
                            key: ValueKey('admin-question-time-${question.id}'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        if (conv != null && onOpenConv != null && !waiting)
                          InkWell(
                            key: convKey,
                            onTap: onOpenConv,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Align(
                                widthFactor: 1,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  l.adminQuestionFromLabel(conv),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: t.brand),
                                ),
                              ),
                            ),
                          ),
                        if (conv != null && (onOpenConv == null || waiting))
                          Text(
                            l.adminQuestionFromLabel(conv),
                            key: convKey,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                    if (waiting) ...[
                      const SizedBox(height: 4),
                      Text(
                        l.adminWaiting,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    if (answer != null && !waiting) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: t.brand,
                            key: savedKey,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              answer,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: t.brand),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (!waiting) ...[
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, color: t.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
