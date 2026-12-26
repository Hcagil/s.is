import 'package:flutter/material.dart';

import '../../../app/brand.dart';
import '../../../app/new_theme.dart';
import 'admin_text.dart';

/// Admin Panels are English whatever the app language is (owner Q-M-00509).
/// It also brings their look: always the new copper one, light or dark as the
/// phone, with the text formats of Admin Panels ([adminTextTheme]) on top.
/// Routes, sheets and dialogs are built under the root navigator, not under
/// the panels, so each one opened from inside wraps its content with this.
Widget adminEnglish(BuildContext context, Widget child) =>
    Localizations.override(
      context: context,
      locale: const Locale('en'),
      child: _AdminLook(child: child),
    );

class _AdminLook extends StatelessWidget {
  const _AdminLook({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = adminTextTheme(
      sisNewTheme(MediaQuery.platformBrightnessOf(context)),
    );
    // A sheet or a dialog has its own surface: no page colour, no glow.
    if (ModalRoute.of(context) is! PageRoute) {
      return Theme(data: theme, child: child);
    }
    // The app's page transition knows only the app's theme, so a panel page
    // paints its colour and glow itself.
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        appBarTheme: theme.appBarTheme.copyWith(
          backgroundColor: Colors.transparent,
        ),
      ),
      child: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: SisGlow(child: child),
      ),
    );
  }
}
