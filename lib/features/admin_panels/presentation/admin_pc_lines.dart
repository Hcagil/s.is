import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../domain/admin_pc.dart';
import 'admin_work_colors.dart';

/// Dot and bar colour of a level; null = no colour.
Color? adminPcColor(AdminPcLevel? level) => switch (level) {
  null => null,
  AdminPcLevel.normal => adminWorkDotColors['running'],
  AdminPcLevel.warn => adminWorkDotColors['shell'],
  AdminPcLevel.high => adminWorkDotColors['stale'],
};

/// Label, optional calm bar, then the value with its colour dot right before it.
/// A number, its unit and its word are never cut or wrapped apart.
class AdminPcLine extends StatelessWidget {
  const AdminPcLine({
    super.key,
    required this.label,
    required this.value,
    required this.semantics,
    this.level,
    this.fraction,
  });

  final String label;
  final String value;
  final String semantics;
  final AdminPcLevel? level;
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final color = adminPcColor(level);
    final muted = SisBrand.of(context).muted;
    final style = Theme.of(context).textTheme.bodyLarge;

    return Semantics(
      label: semantics,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Wrap(
          spacing: 8,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: MediaQuery.textScalerOf(context).scale(72),
              ),
              child: Text(label, style: style?.copyWith(color: muted)),
            ),
            if (fraction != null)
              Container(
                width: 96,
                height: 10,
                decoration: BoxDecoration(
                  border: Border.all(color: muted),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fraction!.clamp(0.0, 1.0),
                    child: ColoredBox(color: SisBrand.of(context).brand),
                  ),
                ),
              ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (color != null) ...[
                    SizedBox(
                      width: 10,
                      height: 10,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(value, style: style, softWrap: false),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
