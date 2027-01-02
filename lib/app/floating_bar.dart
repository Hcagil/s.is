import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'panel_look.dart';
import 'theme.dart';

/// Colours of the floating bottom bar; a theme may supply them. Without one
/// they come from [SisBrand].
class SisFloatingBarColors extends ThemeExtension<SisFloatingBarColors> {
  const SisFloatingBarColors({
    required this.bar,
    required this.stroke,
    required this.shadow,
    required this.muted,
    required this.onSelected,
    required this.badge,
    required this.onBadge,
    required this.selected,
    required this.selectedStroke,
    this.filter,
  });

  /// Null: the bar's usual blur.
  final ImageFilter? filter;

  final Color bar, stroke, shadow, muted, onSelected, badge, onBadge;

  /// One colour is a flat fill, two are a gradient.
  final List<Color> selected;
  final Color selectedStroke;

  @override
  SisFloatingBarColors copyWith() => this;

  @override
  SisFloatingBarColors lerp(SisFloatingBarColors? other, double t) =>
      t < 0.5 ? this : other ?? this;

  static SisFloatingBarColors of(BuildContext context) {
    final own = Theme.of(context).extension<SisFloatingBarColors>();
    if (own != null) return own;
    final b = SisBrand.of(context);
    return SisFloatingBarColors(
      bar: b.surface.withValues(
        alpha: Theme.of(context).brightness == Brightness.dark
            ? 0xF2 / 255
            : 0xF5 / 255,
      ),
      stroke: b.line,
      shadow: const Color(0x33000000),
      muted: b.muted,
      onSelected: b.text,
      selected: [b.surfaceHigh],
      selectedStroke: const Color(0x00000000),
      badge: b.danger,
      // Dark mode's light red needs a dark number.
      onBadge:
          ThemeData.estimateBrightnessForColor(b.danger) == Brightness.light
          ? Colors.black
          : Colors.white,
    );
  }
}

/// A bar with fully round ends, a gap to the screen edges and a soft shadow.
class SisFloatingBar extends StatelessWidget {
  const SisFloatingBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = SisFloatingBarColors.of(context);
    final radius = BorderRadius.circular(34);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: c.shadow,
              offset: const Offset(0, 4),
              blurRadius: 16,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter.grouped(
            filter: c.filter ?? ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Material(
              color: c.bar,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: BorderSide(color: c.stroke),
              ),
              child: SizedBox(
                height: 68,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 6,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A button of [SisFloatingBar]: one filled round shape around icon and name
/// while chosen. Its text does not grow with the system's letter size.
class SisFloatingBarTab extends StatelessWidget {
  const SisFloatingBarTab({
    super.key,
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
    this.labelWidth,
  });

  /// The width every name is laid in, so that all names shrink by the same
  /// factor; null = its own width.
  final double? labelWidth;

  final bool selected;
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SisFloatingBarColors.of(context);
    final color = selected ? c.onSelected : c.muted;
    final radius = BorderRadius.circular(28);
    return MediaQuery.withNoTextScaling(
      child: InkWell(
        borderRadius: radius,
        // The filled shape alone shows the choice.
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        onTap: onTap,
        child: Container(
          // Unchosen keeps the edge, unseen, so the name never changes size.
          decoration: BoxDecoration(
            borderRadius: radius,
            color: selected && c.selected.length == 1 ? c.selected.first : null,
            gradient: selected && c.selected.length > 1
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: c.selected,
                  )
                : null,
            border: Border.all(
              color: selected ? c.selectedStroke : const Color(0x00000000),
            ),
          ),
          // Lifts the name to where the round ends leave it room.
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              BadgeTheme(
                data: BadgeThemeData(
                  backgroundColor: c.badge,
                  textColor: c.onBadge,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: color, size: 22),
                  child: icon,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4.5),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: labelWidth,
                    child: Text(
                      label,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: color),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [base] plus the room a page needs so its last line can be scrolled above
/// whatever floats over its bottom edge.
EdgeInsets sisUnderBar(BuildContext context, EdgeInsets base) {
  final padding = MediaQuery.paddingOf(context);
  // Only panel pages ever run under a top bar.
  final panel = Theme.of(context).extension<PanelSpace>() != null;
  return base +
      EdgeInsets.only(top: panel ? padding.top : 0, bottom: padding.bottom);
}

/// [dock] floats over the bottom of [child], above the bar; [child] runs behind
/// both to the screen edge and reads the covered height from
/// MediaQuery.paddingOf(context).bottom.
class SisUnderDock extends StatelessWidget {
  const SisUnderDock({
    super.key,
    required this.child,
    required this.dock,
    this.fill,
  });

  /// Paints the dock down to the screen edge, so nothing shows through under it.
  final Color? fill;

  final Widget child;
  final Widget dock;

  @override
  Widget build(BuildContext context) {
    final under = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      // The page's own Scaffold already makes room for the keyboard.
      resizeToAvoidBottomInset: false,
      body: child,
      bottomNavigationBar: ColoredBox(
        color: fill ?? Colors.transparent,
        child: Padding(
          padding: EdgeInsets.only(bottom: under),
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: dock,
          ),
        ),
      ),
    );
  }
}
