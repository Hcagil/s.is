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
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  if (line.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(line, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ],
              ),
            ),
            if (send != null) ...[const SizedBox(width: 8), send!],
          ],
        ),
      ),
    );
  }
}
