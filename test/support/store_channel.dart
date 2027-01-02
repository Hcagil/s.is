import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The possible answers the fake store can give to the `openPlayListing`
/// method call.
enum StoreAnswer {
  /// The store opens the Play listing successfully.
  opens,

  /// The store reports that Google Play is not available.
  noPlay,

  /// The store throws a platform exception indicating a failure.
  error,

  /// The store returns a future that never completes (silent).
  silent,
}

/// A test stand‑in for the platform MethodChannel named `sis/store`.
/// It records the methods called and can simulate different responses
/// based on the [answer] field.
class FakeStore {
  /// The current answer the fake store will provide.
  StoreAnswer answer = StoreAnswer.opens;

  /// A list of method names that have been called on this fake store.
  final calls = <String>[];

  /// The MethodChannel used by the app to communicate with the store.
  static const channel = MethodChannel('sis/store');

  /// Installs the mock method call handler on the default binary messenger.
  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, _handle);
  }

  /// Removes the mock method call handler.
  void remove() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }

  /// Handles incoming method calls from the app.
  Future<Object?> _handle(MethodCall call) async {
    calls.add(call.method);
    if (call.method != 'openPlayListing') {
      throw MissingPluginException();
    }
    switch (answer) {
      case StoreAnswer.opens:
        return true;
      case StoreAnswer.noPlay:
        return false;
      case StoreAnswer.error:
        throw PlatformException(code: 'STORE_FAILED');
      case StoreAnswer.silent:
        return Completer<Object?>().future;
    }
  }
}
