import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/floating_bar.dart';

/// A bottom bar of tab buttons, one row that scrolls sideways, at most 5
/// buttons visible, long-press-and-drag to reorder, in the floating bar look.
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

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: const ValueKey('admin-bottom-bar'),
      child: SafeArea(
        top: false,
        child: SisFloatingBar(
          child: LayoutBuilder(
            builder: (context, box) {
              // Whole pixels: a sixth button is then fully out of sight, not
              // left showing by a rounding rest.
              final w = (box.maxWidth / 5).floorToDouble();
              final style = Theme.of(context).textTheme.bodySmall!;
              var widest = 0.0;
              for (final d in destinations.values) {
                final p = TextPainter(
                  text: TextSpan(text: d.label, style: style),
                  textDirection: Directionality.of(context),
                  maxLines: 1,
                )..layout();
                widest = math.max(widest, p.width);
                p.dispose();
              }
              // The tab's room for its name: its width less padding and edge.
              final base = style.fontSize ?? 12;
              final size = widest <= w - 11
                  ? base
                  : math.max(11.0, (base * (w - 11) / widest * 2).floor() / 2);
              final list = ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: false,
                itemCount: order.length,
                itemExtent: w,
                // No square behind the button while it is dragged.
                proxyDecorator: (child, _, _) =>
                    Material(type: MaterialType.transparency, child: child),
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
                    child: SisFloatingBarTab(
                      selected: on,
                      icon: on ? (d.selectedIcon ?? d.icon) : d.icon,
                      label: d.label,
                      labelSize: size,
                      onTap: () => onSelected(id),
                    ),
                  );
                },
              );
              return Center(
                child: SizedBox(width: w * 5, child: list),
              );
            },
          ),
        ),
      ),
    );
  }
}
