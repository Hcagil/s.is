import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web_socket_channel/web_socket_channel.dart'
    show WebSocketChannelException;

import '../core/failure.dart';
import 'sis_http_client.dart';

/// No network or the server did not answer in time.
String get offlineMessage => failureStrings.failOffline;

/// The server answered with an error.
String get serverMessage => failureStrings.failServer;

/// Anything else.
String get genericMessage => failureStrings.failGeneric;

/// Answers with a 5xx status: the status itself, or the database and PostgREST codes that carry one (a JSON body hides the status).
final _serverFault = RegExp(
  r'^(5\d\d|PGRST00\d|(08|40|53|57|58|XX)[0-9A-Z]{3}|55P03)$',
);

/// Whether the server answered [e] only for now: it can take the same request later. Null for a refusal and for anything that is no server answer.
ServerBusy? serverBusy(Object e) {
  final (code, message) = switch (e) {
    PostgrestException(:final code, :final message) => (code ?? '', message),
    StorageException(:final statusCode, :final message) => (
      statusCode ?? '',
      message,
    ),
    _ => ('', ''),
  };
  if (code == '408' || code == '429') return ServerBusy.later;
  if (e is PostgrestException &&
      (code == '401' || code == 'PGRST301' || code == 'PGRST303')) {
    return ServerBusy.signInExpired;
  }
  // Storage answers an expired sign-in with the status of a refusal; only the words differ.
  if (e is StorageException &&
      (message.contains('"exp" claim') || message.contains('jwt expired'))) {
    return ServerBusy.signInExpired;
  }
  return _serverFault.hasMatch(code) ? ServerBusy.fault : null;
}

/// The one place an SDK error becomes words a member reads. The raw error goes to the device log, never to the screen. [typeOnly] logs the error type alone, for errors that can hold a private address or token.
Failure readableFailure(Object e, {bool typeOnly = false}) {
  // A chat that takes only locked messages, or group keys that are out of date: the sender locks and sends again.
  if (e case PostgrestException(code: 'ENCR1' || 'GKEY2')) {
    return const GroupKeysStaleFailure();
  }
  if (e case PostgrestException(code: 'GKEY1')) {
    return const GroupKeysStaleFailure(renew: true);
  }
  // A ClientException carries the request URL, which can hold the Maps key (the Geocoding and Static Maps APIs only take it as ?key=). Mask it before it reaches the log.
  log(
    typeOnly
        ? '${e.runtimeType}'
        : '$e'.replaceAll(RegExp(r'key=[^&\s,)]+'), 'key=<hidden>'),
    name: 'sis.data',
  );

  final offline = switch (e) {
    IOException() || TimeoutException() || ClientException() => true,
    AuthRetryableFetchException() => true,
    // A refused Realtime socket: the SocketException comes wrapped.
    WebSocketChannelException() => true,
    PostgrestException() || StorageException() || AuthException() => false,
    RealtimeSubscribeStatus.timedOut => true,
    _ => false,
  };
  final busy = serverBusy(e);
  final message = offline
      ? offlineMessage
      : switch (e) {
          PostgrestException() ||
          StorageException() ||
          AuthException() => serverMessage,
          _ => genericMessage,
        };

  return NetworkFailure(
    message,
    retryable: offline || busy != null,
    busy: busy,
    retryAfter: busy == null ? null : retryAfterLeft(),
  );
}
