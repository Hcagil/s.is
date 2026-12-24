import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/admin_talk_sending.dart';

/// Counts the owner's presses on Send in [conv], and holds the row the list
/// is anchored at: the newest one when it opened or he last sent. Rows added
/// after it do not move what is being read.
class AdminOwnSends extends ConsumerStatefulWidget {
  const AdminOwnSends({
    super.key,
    required this.conv,
    required this.rows,
    required this.builder,
  });

  final String conv;

  /// Row ids, oldest first.
  final List<String> rows;
  final Widget Function(int sends, String? anchored) builder;

  @override
  ConsumerState<AdminOwnSends> createState() => _AdminOwnSendsState();
}

class _AdminOwnSendsState extends ConsumerState<AdminOwnSends> {
  int _sends = 0;
  String? _anchored;

  @override
  Widget build(BuildContext context) {
    ref.listen(adminSendPressProvider, (_, now) {
      if (now.conv != widget.conv) return;
      setState(() {
        _sends++;
        _anchored = null;
      });
    });
    // Gone or not yet chosen: the newest row.
    if (!widget.rows.contains(_anchored)) {
      _anchored = widget.rows.lastOrNull;
    }
    return widget.builder(_sends, _anchored);
  }
}
