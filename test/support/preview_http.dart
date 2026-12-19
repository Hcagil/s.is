/// A lightweight HTTP helper used by tests.
///
/// The library provides a minimal HTTP client that can send a request
/// to a local server and return the raw response. It is intentionally
/// simple and does not depend on any external packages.
///
/// Only the following imports are allowed:
///   - `dart:io`
///   - `dart:async`
///   - `dart:convert`
///   - `dart:typed_data`
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Represents a raw HTTP response.
///
/// * `status` – The numeric status code.
/// * `headers` – A map of header names (lower‑case) to their last value.
/// * `body` – The raw body bytes.
/// * `text` – Convenience getter that decodes the body as UTF‑8,
///   allowing malformed sequences.
class RawResp {
  /// Creates a [RawResp] with the given status, headers and body.
  RawResp(this.status, this.headers, this.body);

  /// The numeric status code.
  final int status;

  /// Header map. Header names are lower‑case and the last value wins.
  final Map<String, String> headers;

  /// Raw body bytes.
  final List<int> body;

  /// Decodes [body] as UTF‑8, allowing malformed sequences.
  String get text => utf8.decode(body, allowMalformed: true);
}

/// Sends a raw HTTP request to a local server and returns the parsed response.
///
/// The request is sent over a TCP socket to `InternetAddress.loopbackIPv4`
/// on the given [port]. The request line and headers are written manually
/// and the connection is closed after the request is sent.
///
/// Parameters:
/// * `port` – The port to connect to.
/// * `method` – The HTTP method (default: `'GET'`).
/// * `path` – The request path (e.g. `'/foo'`).
/// * `host` – If non‑null, a `Host` header is sent with this value.
/// * `extra` – Additional headers to send.
/// * `timeout` – Timeout for the entire operation.
///
/// The function reads the entire response, parses the status line,
/// headers and body. If the response uses `Transfer-Encoding: chunked`,
/// the chunks are decoded before returning.
///
/// Returns a [RawResp] containing the status code, headers and body bytes.
Future<RawResp> rawRequest(
  int port, {
  String method = 'GET',
  required String path,
  String? host,
  Map<String, String> extra = const {},
  Duration timeout = const Duration(seconds: 10),
}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  try {
    // Build the request.
    final request = StringBuffer();
    request.write('$method $path HTTP/1.1\r\n');
    if (host != null) {
      request.write('Host: $host\r\n');
    }
    for (final entry in extra.entries) {
      request.write('${entry.key}: ${entry.value}\r\n');
    }
    request.write('Connection: close\r\n\r\n');
    socket.write(request.toString());

    // Read the entire response.
    final all = await socket
        .fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d))
        .timeout(timeout);
    final bytes = all.takeBytes();

    // Find the header/body separator (CRLFCRLF).
    int sep = bytes.length;
    for (int i = 0; i + 3 < bytes.length; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        sep = i;
        break;
      }
    }

    // Parse headers.
    final head = latin1.decode(bytes.sublist(0, sep));
    final lines = head.split('\r\n');
    final statusLine = lines.first;
    final status = int.parse(statusLine.split(' ')[1]);

    final headers = <String, String>{};
    for (final line in lines.skip(1)) {
      final idx = line.indexOf(':');
      if (idx == -1) continue;
      final name = line.substring(0, idx).trim().toLowerCase();
      final value = line.substring(idx + 1).trim();
      headers[name] = value;
    }

    // Extract body.
    final bodyStart = sep + 4;
    List<int> body = bytes.sublist(
      bodyStart < bytes.length ? bodyStart : bytes.length,
    );

    // Decode chunked transfer encoding if present.
    if (headers['transfer-encoding'] == 'chunked') {
      final decoded = BytesBuilder();
      int pos = 0;
      while (pos < body.length) {
        // Find CRLF after chunk size line.
        int crlf = body.indexOf(13, pos);
        if (crlf == -1) break;
        final sizeLine = ascii.decode(body.sublist(pos, crlf));
        final size = int.parse(sizeLine.trim(), radix: 16);
        if (size == 0) break;
        pos = crlf + 2; // skip CRLF
        decoded.add(body.sublist(pos, pos + size));
        pos += size + 2; // skip data and trailing CRLF
      }
      body = decoded.takeBytes();
    }

    return RawResp(status, headers, body);
  } finally {
    socket.destroy();
  }
}
