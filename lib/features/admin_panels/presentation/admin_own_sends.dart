import 'package:flutter/widgets.dart';

/// Counts how often a row of the owner's own was added at the end of the list.
class AdminOwnSends extends StatefulWidget {
  const AdminOwnSends({super.key, required this.rows, required this.builder});

  /// Oldest first.
  final List<({String id, bool mine})> rows;
  final Widget Function(int sends) builder;

  @override
  State<AdminOwnSends> createState() => _AdminOwnSendsState();
}

class _AdminOwnSendsState extends State<AdminOwnSends> {
  int _sends = 0;

  @override
  void didUpdateWidget(AdminOwnSends old) {
    super.didUpdateWidget(old);
    if (old.rows.isEmpty) return;
    final from = widget.rows.indexWhere((r) => r.id == old.rows.last.id);
    if (from < 0) return;
    if (widget.rows.skip(from + 1).any((r) => r.mine)) _sends++;
  }

  @override
  Widget build(BuildContext context) => widget.builder(_sends);
}
