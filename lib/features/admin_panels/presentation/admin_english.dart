import 'package:flutter/material.dart';

import 'admin_text.dart';

/// Admin Panels are English whatever the app language is (owner Q-M-00509).
/// It also brings the text formats of Admin Panels ([adminTextTheme]).
/// Routes, sheets and dialogs are built under the root navigator, not under
/// the panels, so each one opened from inside wraps its content with this.
Widget adminEnglish(BuildContext context, Widget child) =>
    Localizations.override(
      context: context,
      locale: const Locale('en'),
      child: Theme(data: adminTextTheme(Theme.of(context)), child: child),
    );
