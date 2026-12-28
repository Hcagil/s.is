import 'package:flutter/material.dart';

import 'brand.dart';
import 'theme.dart';

/// Even spacing: distances of the panel pages.
const panelCardGap = 16.0;
const panelRowPadding = EdgeInsets.all(16);
const panelHeadingPadding = EdgeInsets.fromLTRB(0, 24, 0, 8);

/// Present in a theme = the shared rows and bubbles are spaced evenly. Without
/// it they look as in the main app.
class PanelSpace extends ThemeExtension<PanelSpace> {
  const PanelSpace();

  final double rowMinHeight = 56;
  final EdgeInsets rowPadding = panelRowPadding;
  final EdgeInsets twoLineRowPadding = const EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 8,
  );
  final double bubbleGap = 4;

  @override
  PanelSpace copyWith() => this;

  @override
  PanelSpace lerp(PanelSpace? other, double t) => other ?? this;
}

/// The look of the panel pages, in one place.
List<BoxShadow> panelShadow(BuildContext context) {
  return [
    BoxShadow(
      color: Theme.of(context).cardTheme.shadowColor ?? Colors.black12,
      blurRadius: 16,
      offset: const Offset(0, 6),
    ),
  ];
}

/// One raised group on a page, its row titles heavier; the other groups lie flat.
class PanelGroup extends StatelessWidget {
  const PanelGroup({
    super.key,
    required this.raised,
    this.bold,
    required this.child,
  });

  final bool raised;
  final bool? bold;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final b = SisBrand.of(context);
    final th = Theme.of(context);
    final dark = th.brightness == Brightness.dark;
    return Theme(
      data: th.copyWith(
        cardTheme: th.cardTheme.copyWith(
          color: raised ? (dark ? b.surfaceHigh : b.surface) : b.background,
          elevation: raised ? 8 : 0,
        ),
        textTheme: (bold ?? raised)
            ? th.textTheme.copyWith(
                bodyLarge: th.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              )
            : th.textTheme,
      ),
      child: child,
    );
  }
}

/// The brand with the two lights as strong as on the panel pages.
SisBrand panelLights(SisBrand b) => b.copyWith(
  glow: b.glow.withValues(alpha: .69),
  glowDeep: b.glow.withValues(alpha: .4),
);

/// The page colour with the two soft lights, drawn once and kept as a picture
/// behind [child]: scrolling over it costs no gradient painting.
class PanelLight extends StatefulWidget {
  const PanelLight({super.key, required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  State<PanelLight> createState() => _PanelLightState();
}

class _PanelLightState extends State<PanelLight> {
  final _snapshot = SnapshotController(allowSnapshotting: true);

  @override
  void dispose() {
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = SisBrand.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        SnapshotWidget(
          // New colours = a new picture.
          key: ValueKey((widget.color, b.glow, b.glowDeep)),
          controller: _snapshot,
          autoresize: true,
          child: ColoredBox(
            color: widget.color,
            child: const SisGlow(child: SizedBox.expand()),
          ),
        ),
        widget.child,
      ],
    );
  }
}
