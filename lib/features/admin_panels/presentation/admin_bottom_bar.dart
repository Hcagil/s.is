import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// A bottom bar of tab buttons, one row that scrolls sideways,
/// long-press-and-drag to reorder. All buttons are visible when they fit;
/// else the bar slides.
class AdminBottomBar extends StatelessWidget {
  const AdminBottomBar({
    super.key,
    required this.order,
    required this.destinations,
    required this.selected,
    required this.onSelected,
    required this.onReorder,
  });

  final List<int> order;
  final Map<int, NavigationDestination> destinations;
  final int selected;
  final ValueChanged<int> onSelected;
  final ValueChanged<List<int>> onReorder;

  double _naturalWidth(BuildContext context, String label) {
    final p = TextPainter(
      text: TextSpan(text: label, style: Theme.of(context).textTheme.bodySmall),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = math.max(48.0, p.width + 4);
    p.dispose();
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);

    return Material(
      key: const ValueKey('admin-bottom-bar'),
      color: t.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 80,
          child: LayoutBuilder(
            builder: (context, box) {
              final natural = [
                for (final id in order)
                  _naturalWidth(context, destinations[id]!.label),
              ];
              final sum = natural.fold(0.0, (a, b) => a + b);
              // All visible when they fit; else half of the next one shows.
              final widths = [
                for (final n in natural)
                  sum <= box.maxWidth
                      ? n + (box.maxWidth - sum) / order.length
                      : box.maxWidth / 4.5,
              ];
              return ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                // The bar keeps sideways drags even when all buttons fit:
                // without this a drag on it closed the panels (seen in tests).
                physics: const AlwaysScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: order.length,
                itemExtentBuilder: (i, _) =>
                    i < widths.length ? widths[i] : null,
                onReorderItem: (oldIndex, newIndex) {
                  final next = [...order];
                  next.insert(newIndex, next.removeAt(oldIndex));
                  onReorder(next);
                },
                itemBuilder: (context, i) {
                  final id = order[i];
                  final d = destinations[id]!;
                  final on = id == selected;
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey('admin-bar-$id'),
                    index: i,
                    // Five names must fit side by side: large system text would
                    // cut them.
                    child: MediaQuery.withNoTextScaling(
                      child: InkWell(
                        // The pill alone shows the choice, no square behind it.
                        overlayColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        onTap: () => onSelected(id),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 56,
                              // Keeps the pill off the screen edge on a
                              // narrow button.
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              height: 32,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: on ? t.surfaceHigh : Colors.transparent,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              // Dark mode's light red needs a dark number.
                              child: BadgeTheme(
                                data: BadgeThemeData(
                                  backgroundColor: t.danger,
                                  textColor:
                                      ThemeData.estimateBrightnessForColor(
                                            t.danger,
                                          ) ==
                                          Brightness.light
                                      ? Colors.black
                                      : Colors.white,
                                ),
                                child: on ? (d.selectedIcon ?? d.icon) : d.icon,
                              ),
                            ),
                            const SizedBox(height: 4),
                            // Whole names on narrow phones: only there they shrink.
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                d.label,
                                maxLines: 1,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: on ? t.text : t.muted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
