import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// The one place for text formats in Admin Panels: six kinds, each with one
/// size, weight and line height. Pages use only these names and set no
/// numbers.
///
/// - page name: titleLarge, headlineSmall
/// - heading: titleMedium, titleSmall
/// - row title, also what is typed: bodyLarge
/// - text: bodyMedium
/// - button: labelLarge
/// - side note: bodySmall, labelMedium, labelSmall
ThemeData adminTextTheme(ThemeData base) {
  final muted = base.extension<SisBrand>()!.muted;

  TextStyle? kind(
    TextStyle? s,
    double size,
    FontWeight weight,
    double line, [
    Color? color,
  ]) => s?.copyWith(
    fontSize: size,
    fontWeight: weight,
    height: line / size,
    letterSpacing: 0,
    color: color,
  );

  final t = base.textTheme;
  final pageName = kind(t.titleLarge, 18, FontWeight.w700, 24);
  final heading = kind(t.titleMedium, 16, FontWeight.w700, 24);
  final rowTitle = kind(t.bodyLarge, 16, FontWeight.w400, 24);
  final text = kind(t.bodyMedium, 14, FontWeight.w400, 20);
  final button = kind(t.labelLarge, 14, FontWeight.w500, 20);
  final sideNote = kind(t.bodySmall, 13, FontWeight.w400, 16, muted);
  return base.copyWith(
    textTheme: t.copyWith(
      titleLarge: pageName,
      headlineSmall: pageName,
      titleMedium: heading,
      titleSmall: heading,
      bodyLarge: rowTitle,
      bodyMedium: text,
      labelLarge: button,
      bodySmall: sideNote,
      labelMedium: sideNote,
      labelSmall: sideNote,
    ),
    appBarTheme: base.appBarTheme.copyWith(titleTextStyle: pageName),
    // The app's filled button brings its own size.
    filledButtonTheme: FilledButtonThemeData(
      style: base.filledButtonTheme.style?.copyWith(
        textStyle: WidgetStatePropertyAll(button),
      ),
    ),
  );
}
