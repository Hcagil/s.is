import 'package:flutter/widgets.dart';

/// Counts how often a row of the owner's own was added at the end of the list,
/// and holds the row the list is anchored at: the newest one when it opened or
/// he last sent. Rows added after it do not move what is being read.
class AdminOwnSends extends StatefulWidget {
  const AdminOwnSends({super.key, required this.rows, required this.builder});

  /// Oldest first.
  final List<({String id, bool mine})> rows;
  final Widget Function(int sends, String? anchored) builder;

  @override
  State<AdminOwnSends> createState() => _AdminOwnSendsState();
}

class _AdminOwnSendsState extends State<AdminOwnSends> {
  int _sends = 0;
  String? _anchored;

  @override
  void didUpdateWidget(AdminOwnSends old) {
    super.didUpdateWidget(old);
    if (old.rows.isEmpty) return;
    final from = widget.rows.indexWhere((r) => r.id == old.rows.last.id);
    if (from < 0) return;
    if (widget.rows.skip(from + 1).any((r) => r.mine)) {
      _sends++;
      _anchored = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Gone or not yet chosen: the newest row.
    if (!widget.rows.any((r) => r.id == _anchored)) {
      _anchored = widget.rows.lastOrNull?.id;
    }
    return widget.builder(_sends, _anchored);
  }
}
