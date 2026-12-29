import 'package:flutter/material.dart';

import '../../../app/new_theme.dart';
import '../../../app/panel_glass.dart';
import '../../../app/panel_look.dart';
import '../../../app/theme.dart';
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
    final base = adminTextTheme(
      sisNewTheme(MediaQuery.platformBrightnessOf(context)),
    );
    // A button that cannot be tapped is a plain outline, not a pale copper one.
    final filled = base.filledButtonTheme.style;
    final line = base.colorScheme.outlineVariant;
    final theme = base.copyWith(
      extensions: [
        ...base.extensions.values,
        const PanelSpace(),
        panelLights(base.extension<SisBrand>()!),
        panelBarColors(
          base.extension<SisBrand>()!,
          base.brightness == Brightness.dark,
        ),
      ],
      filledButtonTheme: FilledButtonThemeData(
        style: filled?.copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? base.colorScheme.onSurfaceVariant
                : filled.foregroundColor?.resolve(s),
          ),
          backgroundBuilder: (c, s, child) => s.contains(WidgetState.disabled)
              ? DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: StadiumBorder(side: BorderSide(color: line)),
                  ),
                  child: child,
                )
              : filled.backgroundBuilder!(c, s, child),
        ),
      ),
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
          // Alpha 0 of the page colour: the phone picks its clock colour from it.
          backgroundColor: theme.scaffoldBackgroundColor.withValues(alpha: 0),
        ),
      ),
      child: PanelLight(
        color: theme.scaffoldBackgroundColor,
        // One backdrop for the page's glass: header, writing area, bar.
        child: BackdropGroup(child: child),
      ),
    );
  }
}
