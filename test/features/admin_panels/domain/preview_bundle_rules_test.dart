import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

void main() {
  group('previewNameOk accepts', () {
    final validNames = <String>[
      'index.html',
      'flutter.js',
      'assets/AssetManifest.bin',
      'canvaskit/chromium/canvaskit.wasm',
      'a-b_c/d.e.png',
      'assets/fonts/MaterialIcons-Regular.otf',
      'a/b/c/d/e/f/g/h.js', // 8 levels
      '${'a' * 196}.png', // 200 chars
    ];

    for (final name in validNames) {
      test(name, () {
        expect(previewNameOk(name), isTrue);
      });
    }
  });

  group('previewNameOk refuses', () {
    final invalidNames = <String>[
      '',
      '../x',
      'a/../../x',
      '/abs.js',
      'C:x.js',
      r'a\b.js',
      'a//b.js',
      './a.js',
      'a/./b.js',
      '.last_build_id',
      'a/.hidden.js',
      '.hidden/a.js',
      'a\u0000b.js',
      '%2e%2e/x.js',
      'a%2fb.js',
      '${'a' * 197}.png', // 201 chars
      'a/b/c/d/e/f/g/h/i.js', // 9 levels
      'a/',
      ' a.js',
    ];

    for (final name in invalidNames) {
      test(name, () {
        expect(previewNameOk(name), isFalse);
      });
    }
  });

  test('previewMimeFor table', () {
    expect(previewMimeFor('x.html'), 'text/html; charset=utf-8');
    expect(previewMimeFor('x.js'), 'text/javascript');
    expect(previewMimeFor('x.wasm'), 'application/wasm');
    expect(previewMimeFor('x.json'), 'application/json');
    expect(previewMimeFor('x.bin'), 'application/octet-stream');
    expect(previewMimeFor('x.frag'), 'application/octet-stream');
    expect(previewMimeFor('x.ttf'), 'font/ttf');
    expect(previewMimeFor('x.otf'), 'font/otf');
    expect(previewMimeFor('x.woff2'), 'font/woff2');
    expect(previewMimeFor('x.png'), 'image/png');
    expect(previewMimeFor('x.webp'), 'image/webp');

    expect(previewMimeFor('x.svg'), isNull);
    expect(previewMimeFor('x.HTML'), isNull);
    expect(previewMimeFor('x.map'), isNull);
    expect(previewMimeFor('x.exe'), isNull);
    expect(previewMimeFor('x'), isNull);
  });

  test('limits', () {
    expect(previewMaxFiles, 64);
    expect(previewMaxFileBytes, 12 * 1024 * 1024);
    expect(previewMaxTotalBytes, 32 * 1024 * 1024);
    expect(previewMaxNameChars, 200);
    expect(previewMaxDepth, 8);
  });
}
