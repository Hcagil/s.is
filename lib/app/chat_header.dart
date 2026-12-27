import 'package:flutter/material.dart';

import 'back_button.dart';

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
        SisBackButton(key: backKey, onPressed: onBack),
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
