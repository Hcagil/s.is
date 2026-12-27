import 'package:flutter/material.dart';

import 'tokens.dart';

/// The designer's round glass back button.
class SisBackIcon extends StatelessWidget {
  const SisBackIcon({super.key});

  @override
  Widget build(BuildContext context) {
    // The glass follows the arrow: a light arrow (a photo page, the dark
    // mode) sits on dark glass.
    final ink =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    final dark = ink.computeLuminance() > 0.5;
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: dark ? SisGlass.darkFill : SisGlass.lightFill,
        border: Border.all(
          color: dark ? SisGlass.darkStroke : SisGlass.lightStroke,
        ),
      ),
      child: const Icon(Icons.chevron_left_rounded, size: 26),
    );
  }
}
