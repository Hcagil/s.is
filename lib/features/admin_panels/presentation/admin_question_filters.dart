import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/admin_models.dart';

/// The four group chips above the Questions list, in one row that scrolls
/// sideways when it does not fit; null = All. One choice at a time.
class AdminQuestionFilters extends StatefulWidget {
  const AdminQuestionFilters({
    super.key,
    required this.selected,
    required this.counts,
    required this.onSelected,
  });

  final AdminQuestionGroup? selected;

  /// Questions still to answer per group; All shows their sum.
  final Map<AdminQuestionGroup, int> counts;
  final ValueChanged<AdminQuestionGroup?> onSelected;

  @override
  State<AdminQuestionFilters> createState() => _AdminQuestionFiltersState();
}

class _AdminQuestionFiltersState extends State<AdminQuestionFilters> {
  // The row's side padding: this much can scroll without hiding a chip.
  static const _side = 16.0;
  bool _moreLeft = false;
  bool _moreRight = false;

  final _keys = <AdminQuestionGroup?, GlobalKey>{
    for (final g in [...AdminQuestionGroup.values, null]) g: GlobalKey(),
  };

  // Only this row scrolls sideways; Scrollable.ensureVisible would also move
  // an outer list.
  void _showChosen(Duration duration) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _keys[widget.selected]?.currentContext;
      if (!mounted || chip == null) return;
      unawaited(
        Scrollable.of(chip).position.ensureVisible(
          chip.findRenderObject()!,
          alignment: 0.5,
          duration: duration,
        ),
      );
    });
  }

  // Shows a fade on the side that still hides a chip.
  bool _onMetrics(ScrollMetrics m) {
    final left = m.extentBefore > _side;
    final right = m.extentAfter > _side;
    if (left != _moreLeft || right != _moreRight) {
      setState(() {
        _moreLeft = left;
        _moreRight = right;
      });
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also runs when the width or text size changes.
    MediaQuery.sizeOf(context);
    MediaQuery.textScalerOf(context);
    _showChosen(Duration.zero);
  }

  @override
  void didUpdateWidget(AdminQuestionFilters old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected ||
        !mapEquals(old.counts, widget.counts)) {
      _showChosen(const Duration(milliseconds: 200));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget chip(AdminQuestionGroup? group, String key, String label) =>
        KeyedSubtree(
          key: _keys[group],
          child: ChoiceChip(
            key: ValueKey('admin-questions-filter-$key'),
            label: Text(
              label,
              style: const TextStyle(fontSize: 13, height: 20 / 13),
            ),
            selected: widget.selected == group,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            labelPadding: EdgeInsets.zero,
            // Colour alone shows the choice: a tick would change the width.
            showCheckmark: false,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (_) => widget.onSelected(group),
          ),
        );
    int n(AdminQuestionGroup g) => widget.counts[g] ?? 0;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onMetrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onMetrics(n.metrics),
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            colors: [
              _moreLeft ? Colors.transparent : Colors.black,
              Colors.black,
              Colors.black,
              _moreRight ? Colors.transparent : Colors.black,
            ],
            stops: [0, 28 / rect.width, 1 - 28 / rect.width, 1],
          ).createShader(rect),
          // Always built: a swap would lose the scroll position.
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: _side),
            child: Row(
              spacing: 5,
              children: [
                chip(
                  AdminQuestionGroup.urgent,
                  'urgent',
                  l.adminQuestionsUrgent(n(AdminQuestionGroup.urgent)),
                ),
                chip(
                  AdminQuestionGroup.job,
                  'job',
                  l.adminQuestionsJobWaiting(n(AdminQuestionGroup.job)),
                ),
                chip(
                  AdminQuestionGroup.noRush,
                  'norush',
                  l.adminQuestionsNoRush(n(AdminQuestionGroup.noRush)),
                ),
                chip(
                  null,
                  'all',
                  l.adminQuestionsAll(
                    widget.counts.values.fold(0, (a, b) => a + b),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
