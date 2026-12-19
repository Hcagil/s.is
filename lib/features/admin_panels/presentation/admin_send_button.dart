import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';

class AdminSendButton extends StatelessWidget {
  const AdminSendButton({
    super.key,
    required this.count,
    required this.complete,
    required this.onPressed,
  });

  final int count;
  final bool complete;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);

    return FilledButton(
      onPressed: onPressed,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14),
        ),
        backgroundBuilder: complete && onPressed != null
            ? (context, states, child) => DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.green.shade600,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: child,
              )
            : null,
      ),
      child: Text(l.adminSend(count)),
    );
  }
}
