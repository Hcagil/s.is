import 'package:flutter/material.dart';

import 'round_back.dart';

/// The back button of every page of our own: the round arrow.
class SisBackButton extends StatelessWidget {
  const SisBackButton({super.key, required this.onPressed, this.tooltip});

  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip ?? MaterialLocalizations.of(context).backButtonTooltip,
      // The round glass follows the arrow's colour: without it, dark mode
      // gets light glass.
      color: Theme.of(context).colorScheme.onSurface,
      icon: const SisBackIcon(),
      onPressed: onPressed,
    );
  }
}
