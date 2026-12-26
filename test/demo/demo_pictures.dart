// The pictures of the invented chats, drawn here in code: no photo of a real
// place or person is used.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Every scene the chats use, with its size.
enum DemoScene {
  lake(1200, 800),
  ridge(900, 1200),
  trail(1200, 900),
  city(1200, 800),
  table(1000, 1000);

  const DemoScene(this.width, this.height);

  final int width;
  final int height;
}

/// [scene] as PNG bytes, [width] pixels wide (its own width by default).
Future<Uint8List> demoPhoto(DemoScene scene, {int? width}) {
  final w = width ?? scene.width;
  final h = (scene.height * w / scene.width).round();
  return _png(w, h, (canvas) {
    canvas.scale(w / scene.width, h / scene.height);
    final size = Size(scene.width.toDouble(), scene.height.toDouble());
    switch (scene) {
      case DemoScene.lake:
        _mountains(canvas, size, const [
          Color(0xFFFFD9A0),
          Color(0xFFF08A6B),
          Color(0xFF6C5CB8),
        ], water: true);
      case DemoScene.ridge:
        _mountains(canvas, size, const [
          Color(0xFFBFE3FF),
          Color(0xFF7FB2E8),
          Color(0xFF3B5B9A),
        ]);
      case DemoScene.trail:
        _mountains(canvas, size, const [
          Color(0xFFFFF1C9),
          Color(0xFFA7D59B),
          Color(0xFF2F6B57),
        ], path: true);
      case DemoScene.city:
        _city(canvas, size);
      case DemoScene.table:
        _table(canvas, size);
    }
  });
}

/// A drawn portrait: hair, skin and clothes picked by [seed].
Future<Uint8List> demoPortrait(int seed, {int size = 256}) =>
    _png(size, size, (canvas) {
      canvas.scale(size / 100);
      const grounds = [
        [Color(0xFFFFC9A9), Color(0xFFF58F7C)],
        [Color(0xFFB8E0D2), Color(0xFF5FA8A0)],
        [Color(0xFFC9C6F5), Color(0xFF7D78D8)],
        [Color(0xFFFFE3A3), Color(0xFFF0B24B)],
        [Color(0xFFBBD9F7), Color(0xFF5E93CF)],
        [Color(0xFFF7C5DA), Color(0xFFCF6F9C)],
      ];
      const hairs = [
        Color(0xFF3A2A22),
        Color(0xFF1D1B24),
        Color(0xFF7A4A2B),
        Color(0xFFB98146),
        Color(0xFF57514E),
        Color(0xFF8C2F2B),
      ];
      const skins = [Color(0xFFF2C6A5), Color(0xFFD9A07A), Color(0xFF9A6547)];
      const clothes = [
        Color(0xFF2E4A7D),
        Color(0xFFFFFFFF),
        Color(0xFF2F6B57),
        Color(0xFF6B2E4A),
      ];
      final ground = grounds[seed % grounds.length];
      const all = Rect.fromLTWH(0, 0, 100, 100);
      canvas.drawRect(
        all,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            const Offset(100, 100),
            ground,
          ),
      );
      final hair = Paint()..color = hairs[seed % hairs.length];
      final skin = Paint()..color = skins[(seed * 2) % skins.length];
      final long = seed.isEven;
      if (long) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(27, 22, 46, 58),
            const Radius.circular(23),
          ),
          hair,
        );
      }
      canvas
        ..drawOval(
          const Rect.fromLTWH(12, 76, 76, 60),
          Paint()..color = clothes[seed % clothes.length],
        )
        ..drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(43, 60, 14, 24),
            const Radius.circular(7),
          ),
          skin,
        )
        ..drawOval(const Rect.fromLTWH(33, 28, 34, 42), skin);
      final fringe = Path()
        ..moveTo(31, 46)
        ..quadraticBezierTo(30, 22, 50, 22)
        ..quadraticBezierTo(70, 22, 69, 46)
        ..quadraticBezierTo(62, 36, long ? 48 : 52, 36)
        ..quadraticBezierTo(38, 36, 31, 46)
        ..close();
      canvas.drawPath(fringe, hair);
    });

Future<Uint8List> _png(int w, int h, void Function(Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// Sky, three ridges and, with [water], a lake that mirrors them.
void _mountains(
  Canvas canvas,
  Size size,
  List<Color> tones, {
  bool water = false,
  bool path = false,
}) {
  final w = size.width, h = size.height;
  final horizon = water ? h * 0.62 : h;
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h * 0.7), [
        tones[0],
        tones[1],
      ]),
  );
  canvas.drawCircle(
    Offset(w * 0.68, h * 0.26),
    w * 0.055,
    Paint()..color = const Color(0xFFFFF7E0),
  );
  void ridges() {
    for (var layer = 0; layer < 3; layer++) {
      final base = h * (0.42 + layer * 0.11);
      final shape = Path()..moveTo(0, horizon);
      for (var x = 0.0; x <= w; x += w / 60) {
        final t = x / w * math.pi * 2;
        final y =
            base -
            (math.sin(t * (1.2 + layer * 0.5) + layer * 1.9) * 0.09 +
                    math.sin(t * 3.1 + layer * 4) * 0.035 +
                    (math.sin(x * 0.045 + layer) * 0.008)) *
                h;
        shape.lineTo(x, y);
      }
      shape
        ..lineTo(w, horizon)
        ..close();
      canvas.drawPath(
        shape,
        Paint()..color = Color.lerp(tones[1], tones[2], 0.4 + layer * 0.3)!,
      );
    }
  }

  ridges();
  if (water) {
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, horizon, w, h))
      ..drawRect(
        Rect.fromLTRB(0, horizon, w, h),
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, horizon), Offset(0, h), [
            tones[1],
            tones[2],
          ]),
      );
    final glint = Paint()
      ..color = const Color(0x66FFF7E0)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 16; i++) {
      final y = horizon + 16 + i * (h - horizon) / 17;
      final half = 26 + (i * 37 % 60).toDouble() + i * 4;
      canvas.drawLine(
        Offset(w * 0.68 - half, y),
        Offset(w * 0.68 + half * 0.8, y),
        glint,
      );
    }
    canvas.restore();
  }
  if (path) {
    final trail = Path()
      ..moveTo(w * 0.42, h)
      ..cubicTo(w * 0.62, h * 0.88, w * 0.36, h * 0.8, w * 0.52, h * 0.68)
      ..lineTo(w * 0.535, h * 0.68)
      ..cubicTo(w * 0.42, h * 0.8, w * 0.74, h * 0.88, w * 0.6, h)
      ..close();
    canvas.drawPath(trail, Paint()..color = const Color(0xFFF3E2B8));
    for (var i = 0; i < 9; i++) {
      final x = w * (0.05 + (i * 0.117) % 0.95);
      final top = h * (0.7 + (i * 7 % 5) * 0.03);
      canvas.drawPath(
        Path()
          ..moveTo(x, top)
          ..lineTo(x - 34, top + 120)
          ..lineTo(x + 34, top + 120)
          ..close(),
        Paint()..color = const Color(0xFF1F4A3D),
      );
    }
  }
}

void _city(Canvas canvas, Size size) {
  final w = size.width, h = size.height;
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, h),
        const [Color(0xFF17153B), Color(0xFF5B3A8E), Color(0xFFE0788A)],
        const [0, 0.6, 1],
      ),
  );
  final dice = math.Random(7);
  for (var row = 0; row < 2; row++) {
    var x = -20.0;
    while (x < w) {
      final bw = 70.0 + dice.nextInt(70);
      final top = h * (0.35 + row * 0.18) + dice.nextInt(150);
      canvas.drawRect(
        Rect.fromLTRB(x, top, x + bw, h),
        Paint()
          ..color = row == 0
              ? const Color(0xFF3A2C6B)
              : const Color(0xFF1C1840),
      );
      for (var wy = top + 18; wy < h - 20; wy += 34) {
        for (var wx = x + 12; wx < x + bw - 16; wx += 24) {
          if (dice.nextInt(3) == 0) {
            canvas.drawRect(
              Rect.fromLTWH(wx, wy, 11, 16),
              Paint()..color = const Color(0xCCFFD98A),
            );
          }
        }
      }
      x += bw + 6;
    }
  }
}

void _table(Canvas canvas, Size size) {
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFC79A6B));
  final grain = Paint()
    ..color = const Color(0x22704A24)
    ..strokeWidth = 6;
  for (var y = 30.0; y < size.height; y += 58) {
    canvas.drawLine(Offset(0, y), Offset(size.width, y + 14), grain);
  }
  void disc(Offset at, double r, int color) =>
      canvas.drawCircle(at, r, Paint()..color = Color(color));
  disc(const Offset(372, 422), 252, 0x33000000);
  disc(const Offset(360, 400), 250, 0xFFFDFBF7);
  disc(const Offset(360, 400), 190, 0xFFF1ECE2);
  for (var i = 0; i < 7; i++) {
    final a = i * math.pi * 2 / 7;
    disc(
      Offset(360 + math.cos(a) * 100, 400 + math.sin(a) * 100),
      56,
      [0xFFD9534F, 0xFFE9B44C, 0xFF7FA650][i % 3],
    );
  }
  disc(const Offset(360, 400), 52, 0xFF7FA650);
  disc(const Offset(760, 720), 170, 0x33000000);
  disc(const Offset(750, 700), 168, 0xFFFFFFFF);
  disc(const Offset(750, 700), 112, 0xFF6F4426);
  disc(const Offset(750, 700), 92, 0xFF8A5A35);
}
