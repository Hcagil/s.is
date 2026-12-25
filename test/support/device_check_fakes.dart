// test/support/device_check_fakes.dart
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'google_sign_in_stand_ins.dart';

/// A fake Google Sign‑In platform that mimics the behaviour needed for
/// device‑check tests.
class DriveGooglePlatform extends FakeGooglePlatform {
  DriveGooglePlatform() : super(ios: false);

  bool granted = false;
  bool refuses = false;
  int prompts = 0;
  static const token = 'ya29.secret-access-token';

  @override
  Future<ClientAuthorizationTokenData?> clientAuthorizationTokensForScopes(
    ClientAuthorizationTokensForScopesParameters params,
  ) async {
    if (params.request.promptIfUnauthorized) {
      prompts++;
      if (refuses) {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
        );
      }
      granted = true;
    }
    if (!granted) return null;
    return const ClientAuthorizationTokenData(accessToken: token);
  }
}

/// A very small in‑memory mock of the Google Drive REST API.
class FakeDrive {
  final Map<String, ({String name, String content})> files = {};
  final List<http.Request> requests = [];
  int? failWith;
  int _next = 0;

  String add(String name, String content) {
    final id = 'id${_next++}';
    files[id] = (name: name, content: content);
    return id;
  }

  List<String> get names => files.values.map((e) => e.name).toList();

  late final http.Client client = MockClient(_handler);

  Future<http.Response> _handler(http.Request req) async {
    requests.add(req);
    await Future<void>.delayed(Duration.zero);

    // OAuth2 token endpoint
    if (req.url.host == 'oauth2.googleapis.com') {
      return http.Response(
        jsonEncode({
          'azp': '1234.apps.googleusercontent.com',
          'aud': '1234.apps.googleusercontent.com',
          'sub': '1100220033',
          'email': 'ali@mail.test',
          'email_verified': 'true',
          'scope': 'https://www.googleapis.com/auth/drive.appdata',
          'expires_in': '3599',
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    // Simulate a server error
    if (failWith != null) {
      return http.Response(
        '{"error":{"message":"backend error"}}',
        failWith!,
        headers: {'content-type': 'application/json'},
      );
    }

    // Authorization check
    if (req.headers['authorization'] != 'Bearer ${DriveGooglePlatform.token}') {
      return http.Response('Unauthorized', 401);
    }

    // List files
    if (req.url.path == '/drive/v3/files' && req.method == 'GET') {
      final q = req.url.queryParameters['q'] ?? '';
      final match = RegExp(r"name\s*=\s*'([^']*)'").firstMatch(q);
      final nameFilter = match?.group(1);
      final matched = files.entries
          .where((e) {
            if (nameFilter == null) return true;
            return e.value.name == nameFilter;
          })
          .map((e) => {'id': e.key, 'name': e.value.name})
          .toList();
      return http.Response(jsonEncode({'files': matched}), 200);
    }

    // Create file via multipart upload
    if (req.url.path == '/upload/drive/v3/files' &&
        req.method == 'POST' &&
        req.headers['content-type']!.startsWith('multipart/related')) {
      final body = req.body;
      final nameMatch = RegExp(r'"name"\s*:\s*"([^"]*)"').firstMatch(body);
      final contentMatch = RegExp(
        r'.*\r?\n\r?\n(.*?)(?=\r?\n--)',
        dotAll: true,
      ).firstMatch(body);
      final name = nameMatch?.group(1) ?? 'unnamed';
      final content = contentMatch?.group(1) ?? '';
      final id = add(name, content);
      return http.Response(jsonEncode({'id': id, 'name': name}), 200);
    }

    // Update file via multipart or raw body
    if (req.url.path.startsWith('/upload/drive/v3/files/') &&
        (req.method == 'PATCH' || req.method == 'PUT')) {
      final id = req.url.pathSegments.last;
      if (!files.containsKey(id)) {
        return http.Response('Not Found', 404);
      }
      final body = req.body;
      if (req.headers['content-type']!.startsWith('multipart/related')) {
        final contentMatch = RegExp(
          r'.*\r?\n\r?\n(.*?)(?=\r?\n--)',
          dotAll: true,
        ).firstMatch(body);
        final content = contentMatch?.group(1) ?? '';
        files[id] = (name: files[id]!.name, content: content);
      } else {
        files[id] = (name: files[id]!.name, content: body);
      }
      return http.Response('', 200);
    }

    // Create file via metadata only
    if (req.url.path == '/drive/v3/files' && req.method == 'POST') {
      final body = jsonDecode(req.body);
      final name = body['name'] as String? ?? 'unnamed';
      final id = add(name, '');
      return http.Response(jsonEncode({'id': id, 'name': name}), 200);
    }

    // Get file content
    if (req.url.path.startsWith('/drive/v3/files/') &&
        req.method == 'GET' &&
        req.url.queryParameters['alt'] == 'media') {
      final id = req.url.pathSegments.last;
      if (!files.containsKey(id)) {
        return http.Response('Not Found', 404);
      }
      return http.Response(files[id]!.content, 200);
    }

    // Delete file
    if (req.url.path.startsWith('/drive/v3/files/') && req.method == 'DELETE') {
      final id = req.url.pathSegments.last;
      if (!files.containsKey(id)) {
        return http.Response('Not Found', 404);
      }
      files.remove(id);
      return http.Response('', 204);
    }

    return http.Response('Not Found', 404);
  }
}

/// A fake phone that exposes a block store and device facts via
/// platform channels.
class DevicePhone {
  final List<String> blockCalls = [];
  String? block;
  bool blockBroken = false;
  bool e2e = true;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    final blockChannel = MethodChannel('sis/block_store');
    messenger.setMockMethodCallHandler(blockChannel, (call) async {
      blockCalls.add(call.method);
      await Future<void>.delayed(Duration.zero);
      if (blockBroken) {
        throw PlatformException(
          code: 'unavailable',
          message: 'no Play services',
        );
      }
      switch (call.method) {
        case 'write':
          block = call.arguments as String;
          return null;
        case 'read':
          return block;
        case 'delete':
          block = null;
          return null;
        case 'e2e':
          return e2e;
        default:
          return null;
      }
    });

    final factsChannel = MethodChannel('sis/device_facts');
    messenger.setMockMethodCallHandler(factsChannel, (call) async {
      switch (call.method) {
        case 'facts':
          return {'model': 'Fake Phone', 'os': '14'};
        case 'heat':
          return null;
        default:
          return null;
      }
    });

    addTearDown(() {
      messenger.setMockMethodCallHandler(blockChannel, null);
      messenger.setMockMethodCallHandler(factsChannel, null);
    });
  }
}
