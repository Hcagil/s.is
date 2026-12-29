import 'package:flutter/material.dart';

import '../../../app/panel_look.dart';

/// The header inside a section card (Questions, All tasks): title, a small
/// line under it, and on the right the section's Send button, if it has one.
class AdminQuestionGroupHeader extends StatelessWidget {
  const AdminQuestionGroupHeader({
    super.key,
    required this.title,
    required this.line,
    this.send,
  });

  final String title;
  final String line;
  final Widget? send;

  @override
  Widget build(BuildContext context) {
    // Very large letters: the button goes under, the title keeps one line.
    final big = MediaQuery.textScalerOf(context).scale(16) > 24;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: panelRowPadding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (big)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 1,
                        softWrap: false,
                      ),
                    )
                  else
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                  if (big && send != null) ...[
                    const SizedBox(height: 8),
                    send!,
                  ],
                  if (line.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(line, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ],
              ),
            ),
            if (!big && send != null) ...[const SizedBox(width: 8), send!],
          ],
        ),
      ),
    );
  }
}
