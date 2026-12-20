import 'package:flutter/material.dart';

/// Admin Panels are English whatever the app language is (owner Q-M-00509).
/// Routes, sheets and dialogs are built under the root navigator, not under
/// the panels, so each one opened from inside wraps its content with this.
/// [context] must be inside Admin Panels.
Widget adminEnglish(BuildContext context, Widget child) =>
    Localizations.override(
      context: context,
      locale: const Locale('en'),
      child: child,
    );
