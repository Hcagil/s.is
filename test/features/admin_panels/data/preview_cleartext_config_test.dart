import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();
String noComments(String s) =>
    s.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

void main() {
  test('android: base config forbids cleartext', () {
    final config = noComments(
      read('android/app/src/main/res/xml/network_security_config.xml'),
    );
    expect(
      RegExp(r'<base-config\s+cleartextTrafficPermitted="false"')
          .hasMatch(config),
      isTrue,
      reason: 'Base config should forbid cleartext traffic',
    );
  });

  test('android: only 127.0.0.1 may use cleartext', () {
    final config = noComments(
      read('android/app/src/main/res/xml/network_security_config.xml'),
    );
    final trueMatches = RegExp(r'cleartextTrafficPermitted="true"')
        .allMatches(config)
        .length;
    final domainConfigMatches = RegExp(r'<domain-config')
        .allMatches(config)
        .length;
    final domainMatches = RegExp(
      r'<domain\s+includeSubdomains="false">127\.0\.0\.1</domain>',
    ).allMatches(config).length;
    final includeTrue = config.contains('includeSubdomains="true"');

    expect(trueMatches, 1, reason: 'Only one cleartextTrafficPermitted="true"');
    expect(domainConfigMatches, 1, reason: 'Only one <domain-config>');
    expect(domainMatches, 1, reason: 'Only one <domain> for 127.0.0.1');
    expect(includeTrue, isFalse, reason: 'No includeSubdomains="true"');
  });

  test(
    'android: manifest points at the config and has no blanket cleartext',
    () {
      final manifest = noComments(
        read('android/app/src/main/AndroidManifest.xml'),
      );
      expect(
        manifest.contains(
          'android:networkSecurityConfig="@xml/network_security_config"',
        ),
        isTrue,
        reason: 'Manifest should reference the network security config',
      );
      expect(
        manifest.contains('usesCleartextTraffic'),
        isFalse,
        reason: 'Manifest should not allow blanket cleartext traffic',
      );
    },
  );

  test('ios: only 127.0.0.1 is an ATS exception', () {
    final plist = read('ios/Runner/Info.plist');
    final atsRegex = RegExp(
      r'<key>NSAppTransportSecurity</key>\s*<dict>\s*<key>NSExceptionDomains</key>\s*<dict>\s*<key>127\.0\.0\.1</key>\s*<dict>\s*<key>NSExceptionAllowsInsecureHTTPLoads</key>\s*<true/>\s*<key>NSIncludesSubdomains</key>\s*<false/>\s*</dict>\s*</dict>\s*</dict>',
      multiLine: true,
    );
    expect(
      atsRegex.hasMatch(plist),
      isTrue,
      reason: 'ATS exception for 127.0.0.1 should be present',
    );

    final exceptionAllows = RegExp(
      r'<key>NSExceptionAllowsInsecureHTTPLoads</key>',
    ).allMatches(plist).length;
    expect(
      exceptionAllows,
      1,
      reason: 'Exactly one NSExceptionAllowsInsecureHTTPLoads key',
    );

    expect(
      plist.contains('NSAllowsArbitraryLoads'),
      isFalse,
      reason: 'No NSAllowsArbitraryLoads',
    );
    expect(
      plist.contains('NSAllowsLocalNetworking'),
      isFalse,
      reason: 'No NSAllowsLocalNetworking',
    );
  });

  test('layers: HttpServer and webview_flutter only inside data/', () {
    final dartFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

    bool dataHasServer = false;
    for (final file in dartFiles) {
      final content = file.readAsStringSync();
      final inData = file.path.contains('/data/');
      final hasServer =
          content.contains('HttpServer.bind(') ||
          content.contains('HttpServer.bindSecure(');
      final hasWebview = content.contains('package:webview_flutter');

      if (inData) {
        if (hasServer) dataHasServer = true;
      } else {
        expect(
          hasServer,
          isFalse,
          reason: '${file.path} should not contain HttpServer.bind',
        );
        expect(
          hasWebview,
          isFalse,
          reason: '${file.path} should not import webview_flutter',
        );
      }
    }

    expect(
      dataHasServer,
      isTrue,
      reason: 'At least one data/ file must contain HttpServer.bind',
    );
  });
}
