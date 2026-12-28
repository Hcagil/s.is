import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'floating_bar.dart';
import 'theme.dart';

/// 0 no glass, 1 three separate blurs, 2 one shared backdrop, 3 like 2 with a plain writing area.
const panelGlass = int.fromEnvironment('PANEL_GLASS', defaultValue: 2);

/// Any glass at all.
bool get panelGlassOn => panelGlass != 0;

/// The writing area is glass too.
bool get panelGlassWriting => panelGlass == 1 || panelGlass == 2;

/// The glass areas of a page share one backdrop (see [BackdropGroup]).
bool get panelGlassShared => panelGlass >= 2;

/// The fill of the frosted bars.
Color panelGlassFill(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xB8261D1A)
    : const Color(0x73FFFFFF);

/// The thin light line on the edge of glass.
Color _line(BuildContext c) => Theme.of(c).brightness == Brightness.dark
    ? const Color(0x26FFFFFF)
    : const Color(0xFFFFFFFF);

/// Little blur, so shapes stay recognisable, colours a bit stronger.
final ImageFilter panelBlur = ImageFilter.compose(
  outer: const ColorFilter.matrix(<double>[
    1.3935, -0.3575, -0.036, 0, 0, //
    -0.1065, 1.1425, -0.036, 0, 0, //
    -0.1065, -0.3575, 1.464, 0, 0, //
    0, 0, 0, 1, 0,
  ]),
  inner: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
);

/// Frosted glass behind [child], clipped to it.
class PanelGlass extends StatelessWidget {
  const PanelGlass({
    super.key,
    this.header = false,
    this.writing = false,
    required this.child,
  });

  /// The writing area, which form 3 leaves plain.
  final bool writing;

  /// A header has its line at the bottom, anything else at the top.
  final bool header;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (writing ? !panelGlassWriting : !panelGlassOn) return child;
    final edge = BorderSide(color: _line(context), width: 1.5);
    return DecoratedBox(
      decoration: const BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 12,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: ClipRect(
        child: BackdropFilter.grouped(
          filter: panelBlur,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: panelGlassFill(context),
              border: Border(
                top: header ? BorderSide.none : edge,
                bottom: header ? edge : BorderSide.none,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The bottom bar as glass.
SisFloatingBarColors panelBarColors(SisBrand brand, bool dark) =>
    SisFloatingBarColors(
      bar: dark ? const Color(0xB8261D1A) : const Color(0x73FFFFFF),
      filter: panelBlur,
      stroke: dark ? const Color(0x66FFFFFF) : const Color(0xFFFFFFFF),
      shadow: const Color(0x33000000),
      muted: brand.text,
      onSelected: brand.text,
      selected: [brand.surfaceHigh],
      selectedStroke: const Color(0x00000000),
      badge: brand.danger,
      onBadge: dark ? Colors.black : Colors.white,
    );

/// A [header] lying over the top of a page that runs under it. The page is told
/// the header's real height as its top padding, so nothing rests hidden.
class PanelUnderHeader extends StatefulWidget {
  const PanelUnderHeader({
    super.key,
    required this.header,
    required this.builder,
  });

  final Widget? header;
  final Widget Function(BuildContext context, double top) builder;

  @override
  State<PanelUnderHeader> createState() => _PanelUnderHeaderState();
}

class _PanelUnderHeaderState extends State<PanelUnderHeader> {
  final _key = GlobalKey();
  double? _height;

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = _key.currentContext?.size?.height;
      if (size != null && size != _height) setState(() => _height = size);
    });
  }

  @override
  Widget build(BuildContext context) {
    final double top = widget.header == null
        ? 0
        : _height ?? MediaQuery.textScalerOf(context).scale(48) + 16;
    if (widget.header != null) _measure();
    return MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(padding: MediaQuery.paddingOf(context).copyWith(top: top)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Builder(builder: (c) => widget.builder(c, top)),
          if (widget.header case final h?)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: NotificationListener<SizeChangedLayoutNotification>(
                onNotification: (_) {
                  _measure();
                  return false;
                },
                child: SizeChangedLayoutNotifier(
                  child: KeyedSubtree(key: _key, child: h),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
