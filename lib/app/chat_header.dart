import 'package:flutter/material.dart';

import 'round_back.dart';

/// The header row of a chat screen.
class SisChatHeader extends StatelessWidget {
  const SisChatHeader({
    super.key,
    required this.onBack,
    required this.title,
    this.actions = const [],
    this.backKey,
  });

  final VoidCallback onBack;
  final Widget title;
  final List<Widget> actions;
  final Key? backKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          key: backKey,
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          // The round glass follows the arrow's colour: without it, dark mode
          // gets light glass.
          color: Theme.of(context).colorScheme.onSurface,
          icon: const SisBackIcon(),
          onPressed: onBack,
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: title,
          ),
        ),
        ...actions,
      ],
    );
  }
}
