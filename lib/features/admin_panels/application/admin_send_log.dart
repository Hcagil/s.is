import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Requests the app sends by itself, at most, in any 60 minutes.
const adminAutoPerHour = 120;

/// Places of the server's hourly limit the app never uses by itself.
const adminOwnerReserve = 60;

/// The server's limit for these sends per hour.
const _serverPerHour = 240;

final adminSendLogProvider = Provider<AdminSendLog>((_) => AdminSendLog());

/// When messages went out in the last hour. Kept for the life of the app: a lock or leaving the screen does not clear it.
final class AdminSendLog {
  final List<DateTime> _own = [];
  final List<DateTime> _auto = [];

  /// The owner sent one. Never held back.
  void own(DateTime now) {
    _prune(now);
    _own.add(now);
  }

  /// Takes one place for a request the app sends by itself; false when there is none.
  bool takeAuto(DateTime now) {
    _prune(now);
    if (_auto.length >= adminAutoPerHour ||
        _own.length + _auto.length >= _serverPerHour - adminOwnerReserve) {
      return false;
    }
    _auto.add(now);
    return true;
  }

  void _prune(DateTime now) {
    const hour = Duration(hours: 1);
    _own.removeWhere((t) => now.difference(t).abs() > hour);
    _auto.removeWhere((t) => now.difference(t).abs() > hour);
  }
}
