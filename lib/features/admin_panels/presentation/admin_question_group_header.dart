import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// The header inside a section card (Questions, Tasks left): title, a small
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
    final t = SisBrand.of(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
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
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: t.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    line,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w400,
                      color: Color.lerp(t.muted, t.text, 0.5),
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
