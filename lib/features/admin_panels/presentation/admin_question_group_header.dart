import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// The header inside a section card: title, status line under it, the
/// section's Send button on the right (none when everything is sent).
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
    final t = SisBrand.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: t.text,
                    ),
                  ),
                  Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      color: t.muted,
                    ),
                  ),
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
