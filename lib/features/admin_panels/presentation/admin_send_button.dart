import 'package:flutter/material.dart';

import '../../../app/tokens.dart';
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

    final theme = Theme.of(context);
    // Grey until something can be sent; green only when all are answered
    // (owner Q-M-00491); in between the look's own main button.
    final off = onPressed == null;
    final green = complete && !off;
    final success = theme.brightness == Brightness.dark
        ? SisPalette.dark.success
        : SisPalette.light.success;
    return FilledButton(
      onPressed: onPressed,
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 16),
        ),
        backgroundColor: off
            ? WidgetStatePropertyAll(theme.colorScheme.surfaceContainerHighest)
            : null,
        foregroundColor: off
            ? WidgetStatePropertyAll(theme.colorScheme.onSurfaceVariant)
            : green
            ? WidgetStatePropertyAll(theme.colorScheme.onPrimary)
            : null,
        backgroundBuilder: off || green
            ? (context, states, child) => DecoratedBox(
                decoration: BoxDecoration(
                  color: green ? success : null,
                  borderRadius: BorderRadius.circular(SisSizes.radiusButton),
                ),
                child: child,
              )
            : null,
      ),
      child: Text(l.adminSend(count)),
    );
  }
}
