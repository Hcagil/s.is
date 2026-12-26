import 'dart:convert';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// A Drive answer that was not success.
class DriveError implements Exception {
  DriveError(this.status, this.body);
  final int status;
  final String body;
}

/// No token without asking.
class DriveNotAllowed implements Exception {}

class DriveAppFolder {
  DriveAppFolder(this._initGoogle);
  final Future<void> Function() _initGoogle;
  Future<void>? _ready;

  // Opening the page and a tap can overlap; Google must be initialised once.
  Future<void> _ensureGoogle() => _ready ??= _initGoogle().onError((e, s) {
    _ready = null;
    Error.throwWithStackTrace(e!, s);
  });
  static const scope = 'https://www.googleapis.com/auth/drive.appdata';
  static const _name = 'sis-device-check.txt';

  Future<String> ask() async {
    await _ensureGoogle();
    final a = await GoogleSignIn.instance.authorizationClient.authorizeScopes([
      scope,
    ]);
    final response = await http
        .post(
          Uri.parse('https://oauth2.googleapis.com/tokeninfo'),
          body: {'access_token': a.accessToken},
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as Map)['scope'] as String? ??
          'not told';
    }
    return 'not told';
  }

  Future<String> _token() async {
    await _ensureGoogle();
    final a = await GoogleSignIn.instance.authorizationClient
        .authorizationForScopes([scope]);
    if (a == null) throw DriveNotAllowed();
    return a.accessToken;
  }

  Future<List<String>> _ids(String token) async {
    final response = await http
        .get(
          Uri.https('www.googleapis.com', '/drive/v3/files', {
            'spaces': 'appDataFolder',
            'q': "name='$_name'",
            'fields': 'files(id)',
            'orderBy': 'modifiedTime desc',
          }),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 30));
    _check(response);
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final files = json['files'] as List<dynamic>?;
    return (files ?? [])
        .map((e) => (e as Map<String, dynamic>)['id'] as String)
        .toList();
  }

  Future<int> count() async {
    return (await _ids(await _token())).length;
  }

  Future<String?> read() async {
    final token = await _token();
    final ids = await _ids(token);
    if (ids.isEmpty) return null;
    final id = ids.first;
    final response = await http
        .get(
          Uri.https('www.googleapis.com', '/drive/v3/files/$id', {
            'alt': 'media',
          }),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 30));
    _check(response);
    return response.body;
  }

  Future<void> write(String value) async {
    final token = await _token();
    await remove(token);
    final boundary = 'sisdevicecheck';
    final headerValue = 'multipart/related; boundary=$boundary';
    final metadata = jsonEncode({
      'name': _name,
      'parents': ['appDataFolder'],
    });
    final body =
        '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metadata\r\n--$boundary\r\nContent-Type: text/plain\r\n\r\n$value\r\n--$boundary--';
    final response = await http
        .post(
          Uri.parse(
            'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart',
          ),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': headerValue,
          },
          body: body,
        )
        .timeout(const Duration(seconds: 30));
    _check(response);
  }

  Future<void> remove([String? token]) async {
    final t = token ?? await _token();
    final ids = await _ids(t);
    for (final id in ids) {
      final response = await http
          .delete(
            Uri.https('www.googleapis.com', '/drive/v3/files/$id'),
            headers: {'Authorization': 'Bearer $t'},
          )
          .timeout(const Duration(seconds: 30));
      _check(response);
    }
  }

  void _check(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DriveError(response.statusCode, response.body);
    }
  }
}
