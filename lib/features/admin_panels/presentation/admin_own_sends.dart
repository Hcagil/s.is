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
    this.opensAt,
    required this.builder,
  });

  final String conv;

  /// Row ids, oldest first.
  final List<String> rows;

  /// The row the conversation opens at, or null (the newest). It counts only
  /// once: what arrives later never moves the owner to another row.
  final String? opensAt;
  final Widget Function(int sends, String? anchored, bool atOpened) builder;

  @override
  ConsumerState<AdminOwnSends> createState() => _AdminOwnSendsState();
}

class _AdminOwnSendsState extends ConsumerState<AdminOwnSends> {
  int _sends = 0;
  String? _anchored;
  bool _opened = false;
  bool _atOpened = false;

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
      _atOpened = !_opened && widget.opensAt != null;
      _anchored = _atOpened ? widget.opensAt : widget.rows.lastOrNull;
      _opened = _opened || widget.rows.isNotEmpty;
    }
    return widget.builder(_sends, _anchored, _atOpened);
  }
}
