import 'package:flutter/material.dart';

import 'theme.dart';

/// The writing box under a chat: attach, the field, send.
class SisWritingBox extends StatelessWidget {
  const SisWritingBox({
    super.key,
    required this.attach,
    required this.field,
    required this.send,
    this.topGap = 8,
    this.bottomGap = 8,
  });

  final Widget attach;
  final Widget field;
  final Widget send;
  final double topGap;
  final double bottomGap;

  /// The field's look; the theme gives its round outline.
  static InputDecoration fieldDecoration({
    required String hint,
    Widget? suffix,
    bool compact = false,
  }) => InputDecoration(
    hintText: hint,
    suffixIcon: suffix,
    isDense: compact,
    contentPadding: EdgeInsets.symmetric(
      horizontal: 16,
      vertical: compact ? 8 : 12,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Material(
      color: SisBrand.of(context).surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).colorScheme.outline),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(6, topGap, 10, bottomGap),
            child: Row(
              children: [
                attach,
                Expanded(child: field),
                const SizedBox(width: 8),
                send,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
