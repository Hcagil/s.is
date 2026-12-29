// test/support/black_hole_relay.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

class BlackHoleRelay {
  BlackHoleRelay(this.target);
  final Uri target; // upstream host and port
  final log = <String>[]; // diagnostic lines

  ServerSocket? _server;
  bool _swallow = false;
  final _connections = <_Connection>[];

  Future<String> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleAccept);
    final port = _server!.port;
    return 'http://127.0.0.1:$port';
  }

  bool _refuse = false;

  /// [refuse]: fail at once, as a phone with no network does.
  bool _hold = false;

  /// [hold]: as TCP on a surviving connection; bytes are delivered on [open].
  void cut({bool refuse = false, bool hold = false}) {
    _swallow = true;
    _hold = hold;
    _refuse = refuse;
    if (refuse) {
      for (final conn in List<_Connection>.from(_connections)) {
        conn.destroy();
      }
      _connections.clear();
    }
    log.add('${DateTime.now().toIso8601String()} CUT');
  }

  void open() {
    _swallow = false;
    _refuse = false;
    log.add('${DateTime.now().toIso8601String()} OPEN');
    _hold = false;
    for (final conn in _connections) {
      conn.flush();
    }
    for (final conn in List<_Connection>.from(_connections)) {
      if (conn.heldDuringCut) {
        conn.destroy();
        _connections.remove(conn);
      } else if (conn.lostBytes && !conn.upgraded) {
        conn.destroy();
        _connections.remove(conn);
      }
    }
  }

  Completer<void>? _beat;
  Future<void> nextHeartbeatReply() {
    final beat = Completer<void>();
    _beat = beat;
    return beat.future;
  }

  Future<void> stop() async {
    for (final conn in List<_Connection>.from(_connections)) {
      conn.destroy();
    }
    _connections.clear();
    await _server?.close();
    _server = null;
  }

  void _handleAccept(Socket client) {
    final conn = _Connection(client, this);
    _connections.add(conn);
    if (_refuse) {
      log.add('${DateTime.now().toIso8601String()} accept refused');
      client.destroy();
      return;
    }
    if (_swallow) {
      log.add('${DateTime.now().toIso8601String()} accept held');
      conn.heldDuringCut = true;
    } else {
      log.add('${DateTime.now().toIso8601String()} accept');
      conn.connectUpstream();
    }
  }
}

class _Connection {
  _Connection(this.client, this.relay) {
    client.listen(
      _onClientData,
      onError: _onClientError,
      onDone: _onClientDone,
    );
  }

  final Socket client;
  final BlackHoleRelay relay;
  Socket? upstream;
  bool heldDuringCut = false;
  bool lostBytes = false;
  bool upgraded = false;
  final _clientBuffer = <int>[];

  void connectUpstream() async {
    try {
      upstream = await Socket.connect(relay.target.host, relay.target.port);
      upstream!.listen(
        _onUpstreamData,
        onError: _onUpstreamError,
        onDone: _onUpstreamDone,
      );
      // forward any buffered client data
      if (_clientBuffer.isNotEmpty) {
        try {
          upstream!.add(_clientBuffer);
        } catch (_) {}
        _clientBuffer.clear();
      }
      upstream!.done.catchError((Object _) {});
    } catch (_) {
      // ignore connect errors
    }
  }

  void _onClientData(List<int> data) {
    final text = latin1.decode(data);
    final firstLine = text.split('\n').first;
    final method = firstLine.split(' ').first;
    final isRequest = [
      'GET',
      'POST',
      'PATCH',
      'DELETE',
      'HEAD',
    ].contains(method);
    final what = isRequest ? firstLine : 'bytes ${data.length}';
    relay.log.add(
      '${DateTime.now().toIso8601String()} ${relay._swallow ? "DROP" : "PASS"} $what',
    );
    if (relay._swallow) {
      if (relay._hold) {
        _heldUp.add(data);
      } else {
        lostBytes = true;
      }
      return;
    }
    if (upstream != null) {
      try {
        upstream!.add(data);
      } catch (_) {}
    } else {
      _clientBuffer.addAll(data);
    }
    if (!upgraded && text.toLowerCase().contains('upgrade: websocket')) {
      upgraded = true;
    }
  }

  void _onClientError(Object e) {
    if (!relay._swallow && !heldDuringCut) destroy();
  }

  void _onClientDone() {
    if (!relay._swallow && !heldDuringCut) destroy();
  }

  void _onUpstreamData(List<int> data) {
    final text = latin1.decode(data);
    if (relay._swallow) {
      if (relay._hold) {
        _heldDown.add(data);
      } else {
        lostBytes = true;
      }
      return;
    }
    try {
      client.add(data);
    } catch (_) {}
    final beat = relay._beat;
    if (text.contains('phoenix') && beat != null && !beat.isCompleted) {
      beat.complete();
    }
  }

  void _onUpstreamError(Object e) {
    if (!relay._swallow && !heldDuringCut) destroy();
  }

  void _onUpstreamDone() {
    if (!relay._swallow && !heldDuringCut) destroy();
  }

  final _heldUp = <List<int>>[];
  final _heldDown = <List<int>>[];

  void flush() {
    try {
      for (final d in _heldUp) {
        upstream?.add(d);
      }
      for (final d in _heldDown) {
        client.add(d);
      }
    } catch (_) {}
    _heldUp.clear();
    _heldDown.clear();
  }

  void destroy() {
    try {
      client.destroy();
    } catch (_) {}
    try {
      upstream?.destroy();
    } catch (_) {}
  }
}
