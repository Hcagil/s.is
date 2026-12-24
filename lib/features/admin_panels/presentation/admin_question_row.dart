import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';
import 'admin_talk_time.dart';

class AdminQuestionRow extends StatelessWidget {
  const AdminQuestionRow({
    super.key,
    required this.question,
    required this.waiting,
    required this.onTap,
    this.answerText,
    this.onOpenConv,
  });

  final AdminQuestion question;
  final bool waiting;
  final VoidCallback onTap;
  final String? answerText;
  final VoidCallback? onOpenConv;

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
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      question.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                        color: waiting ? t.muted : t.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (adminQuestionTime(l, question.at, DateTime.now())
                            case final time?)
                          Text(
                            time,
                            key: ValueKey('admin-question-time-${question.id}'),
                            style: TextStyle(color: t.muted, fontSize: 12),
                          ),
                        if (conv != null && onOpenConv != null && !waiting)
                          InkWell(
                            key: convKey,
                            onTap: onOpenConv,
                            child: Text(
                              l.adminQuestionFromLabel(conv),
                              style: TextStyle(color: t.brand, fontSize: 12),
                            ),
                          ),
                        if (conv != null && (onOpenConv == null || waiting))
                          Text(
                            l.adminQuestionFromLabel(conv),
                            key: convKey,
                            style: TextStyle(color: t.muted, fontSize: 12),
                          ),
                      ],
                    ),
                    if (waiting) ...[
                      const SizedBox(height: 4),
                      Text(
                        l.adminWaiting,
                        style: TextStyle(color: t.muted, fontSize: 12),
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
                              style: TextStyle(color: t.brand, fontSize: 14),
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
                Icon(Icons.chevron_right, size: 20, color: t.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
