import 'package:flutter/material.dart';

import 'round_back.dart';
import 'theme.dart';
import 'tokens.dart';

/// The designer's copper colours for the new look.
SisBrand sisCopper(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final p = dark ? SisPalette.dark : SisPalette.light;
  return SisBrand(
    background: p.background,
    surface: p.surface,
    surfaceHigh: p.surfaceHigh,
    text: p.text,
    muted: p.muted,
    line: p.line,
    brand: p.copper,
    brandDeep: p.copper,
    onBrand: p.onCopper,
    theirs: p.theirs,
    theirsStroke: p.theirsStroke,
    glow: p.glow,
    glowDeep: const Color(0x00000000),
    danger: p.danger,
    badge: p.champagne,
    onBadge: p.onChampagne,
    bubbleStart: p.bubbleStart,
    bubbleEnd: p.bubbleEnd,
    onBubble: p.onBubble,
    newLook: true,
    prism: (dark ? SisBrand.dark : SisBrand.light).prism,
  );
}

/// The new look's theme, beside the old [sisTheme]: the old builder with the
/// copper colours, then the new look's shapes on top.
ThemeData sisNewTheme(Brightness brightness) {
  final t = sisCopper(brightness);
  final p = brightness == Brightness.dark ? SisPalette.dark : SisPalette.light;
  final base = sisTheme(brightness, brand: t);
  final input = BorderRadius.circular(SisSizes.radiusInput);
  final card = BorderRadius.circular(SisSizes.radiusCard);
  final button = BorderRadius.circular(SisSizes.radiusButton);
  final onFill = t.onBrand!;
  final title = base.textTheme.titleLarge?.copyWith(
    fontWeight: FontWeight.w600,
    fontSize: SisSizes.textTitlePage,
    letterSpacing: -0.3,
  );
  final border = OutlineInputBorder(
    borderRadius: input,
    borderSide: BorderSide(color: t.line),
  );
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      onPrimary: onFill,
      secondaryContainer: t.surfaceHigh,
      onSecondaryContainer: t.text,
      onSecondary: onFill,
      tertiary: t.brand,
      onTertiary: onFill,
      onError: onFill,
    ),
    textTheme: base.textTheme.copyWith(
      titleLarge: title,
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    ),
    appBarTheme: base.appBarTheme.copyWith(
      centerTitle: true,
      titleTextStyle: title,
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const SisBackIcon(),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            minimumSize: const Size(64, SisSizes.buttonHeight),
            shape: RoundedRectangleBorder(borderRadius: button),
            textStyle: const TextStyle(
              fontFamily: 'Inter',
              fontWeight: FontWeight.w600,
              fontSize: SisSizes.textButton,
            ),
          ).copyWith(
            backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
            foregroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.disabled)
                  ? Color.lerp(p.background, p.onChampagne, .5)
                  : p.onChampagne,
            ),
            backgroundBuilder: (_, states, child) {
              final off = states.contains(WidgetState.disabled);
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      for (final c in [p.buttonStart, p.buttonEnd])
                        off ? Color.lerp(p.background, c, .5)! : c,
                    ],
                  ),
                  borderRadius: button,
                  boxShadow: off
                      ? null
                      : [
                          BoxShadow(
                            color: p.buttonGlow,
                            offset: const Offset(0, 8),
                            blurRadius: 24,
                          ),
                        ],
                ),
                child: child,
              );
            },
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, SisSizes.buttonHeight),
        foregroundColor: t.text,
        side: BorderSide(color: t.line),
        shape: RoundedRectangleBorder(borderRadius: button),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: button),
      ),
    ),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
      foregroundColor: onFill,
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      helperMaxLines: 5,
      errorMaxLines: 5,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: input,
        borderSide: BorderSide(color: t.brand, width: 1.5),
      ),
    ),
    cardTheme: base.cardTheme.copyWith(
      elevation: 4,
      shadowColor: p.cardShadow,
      shape: RoundedRectangleBorder(
        borderRadius: card,
        side: BorderSide(color: t.line),
      ),
    ),
    switchTheme: base.switchTheme.copyWith(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? onFill : t.muted,
      ),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: Color.alphaBlend(p.sheet, p.background),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(SisSizes.radiusSheet),
        ),
      ),
    ),
  );
}

/// Carries the new look into a route or overlay that is built under the app's
/// own theme; outside the new look it changes nothing. Call it with the
/// opener's context before the route is built.
Widget Function(Widget) sisKeepLook(BuildContext context) {
  final theme = Theme.of(context);
  final brand = theme.extension<SisBrand>();
  if (brand == null || !brand.newLook) return (child) => child;
  // A panel page's theme is see-through (the page paints behind it); a page
  // opened on top needs its own colour, or it is black.
  final data = theme.scaffoldBackgroundColor == Colors.transparent
      ? theme.copyWith(
          scaffoldBackgroundColor: brand.background,
          appBarTheme: theme.appBarTheme.copyWith(
            backgroundColor: brand.background,
          ),
        )
      : theme;
  return (child) => Theme(data: data, child: child);
}
