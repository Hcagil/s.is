import 'package:flutter/material.dart';

/// The designer's design tokens (handoff sis-tokens.json).
///
/// Values live only here. docs/DESIGN.md section 10 is changed first.
class SisPalette {
  const SisPalette({
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.sheet,
    required this.text,
    required this.muted,
    required this.line,
    required this.copper,
    required this.onCopper,
    required this.champagne,
    required this.onChampagne,
    required this.buttonStart,
    required this.buttonEnd,
    required this.danger,
    required this.success,
    required this.bubbleStart,
    required this.bubbleEnd,
    required this.onBubble,
    required this.theirs,
    required this.theirsStroke,
    required this.glow,
    required this.cardShadow,
    required this.buttonGlow,
    required this.readReceipt,
  });

  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color sheet;
  final Color text;
  final Color muted;
  final Color line;
  final Color copper;
  final Color onCopper;
  final Color champagne;
  final Color onChampagne;
  final Color buttonStart;
  final Color buttonEnd;
  final Color danger;
  final Color success;
  final Color bubbleStart;
  final Color bubbleEnd;
  final Color onBubble;
  final Color theirs;
  final Color theirsStroke;
  final Color glow;
  final Color cardShadow;
  final Color buttonGlow;
  final Color readReceipt;

  static const light = SisPalette(
    background: Color(0xFFFBF7F4),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFF3EAE4),
    sheet: Color(0xF5FFFFFF),
    text: Color(0xFF1E1614),
    muted: Color(0xFF6E5D56),
    line: Color(0xFFE6DAD3),
    copper: Color(0xFF9A5F3D),
    onCopper: Color(0xFFFFFFFF),
    champagne: Color(0xFFEDD3BF),
    onChampagne: Color(0xFF171210),
    buttonStart: Color(0xFFF8E6D6),
    buttonEnd: Color(0xFFE3C2A8),
    danger: Color(0xFFC23B38),
    success: Color(0xFF277A57),
    bubbleStart: Color(0xFF9E6849),
    bubbleEnd: Color(0xFF80543B),
    onBubble: Color(0xFFFFFFFF),
    theirs: Color(0xFFFFFFFF),
    theirsStroke: Color(0xFFE6DAD3),
    glow: Color(0x8CE9C9B3),
    cardShadow: Color(0x1F4A2E1F),
    buttonGlow: Color(0x2E9A5F3D),
    readReceipt: Color(0xBF8FEAF2),
  );

  static const dark = SisPalette(
    background: Color(0xFF171210),
    surface: Color(0xFF261D1A),
    surfaceHigh: Color(0xFF382B26),
    sheet: Color(0xF22A201C),
    text: Color(0xFFF8F4F1),
    muted: Color(0xFFB9ABA5),
    line: Color(0x99493A34),
    copper: Color(0xFFC58B68),
    onCopper: Color(0xFF171210),
    champagne: Color(0xFFF1D9C7),
    onChampagne: Color(0xFF171210),
    buttonStart: Color(0xFFF8E6D6),
    buttonEnd: Color(0xFFE3C2A8),
    danger: Color(0xFFEF7775),
    success: Color(0xFF71C6A0),
    bubbleStart: Color(0xFF9E6849),
    bubbleEnd: Color(0xFF80543B),
    onBubble: Color(0xFFF8F4F1),
    // Dark is #FFFFFF14 laid over the dark background, stored opaque.
    theirs: Color(0xFF292523),
    theirsStroke: Color(0x1AFFFFFF),
    glow: Color(0x806B3D26),
    cardShadow: Color(0x59000000),
    buttonGlow: Color(0x40F1D9C7),
    readReceipt: Color(0xBF8FEAF2),
  );
}

/// The initials circle, the same copper in both modes and whatever the accent.
abstract final class SisInitials {
  static const start = Color(0xFFA86E4C);
  static const end = Color(0xFF6E4632);
  static const ring = Color(0xFFD9A280);
  static const ink = Color(0xFFF8F4F1);
}

/// The chosen tab of the bottom bar in the dark mode; light has the button's
/// champagne. Measured on the designer's Profile drawing.
abstract final class SisDarkTab {
  static const start = Color(0xFF8E6442);
  static const end = Color(0xFF684B34);
}

/// The chosen filter above the chats in the dark mode; light has champagne.
/// Measured on SCR-010.
abstract final class SisDarkChip {
  static const fill = Color(0xFF785944);
  static const line = Color(0xFF886D5B);
}

/// The track of a switch that is off. Measured on SCR-045.
abstract final class SisSwitchOff {
  static const light = Color(0xFFDFDDDC);
  static const dark = Color(0xFF454140);
}

/// The glass of round buttons and bars.
abstract final class SisGlass {
  static const lightFill = Color(0xC7FFFFFF);
  static const darkFill = Color(0x12FFFFFF);
  static const lightStroke = Color(0x141E1614);
  static const darkStroke = Color(0x1FFFFFFF);
}

/// Admin Panels' connection icons on the light cream, 3:1 or better. Dark
/// keeps the plain green and orange.
abstract final class SisConnection {
  static const connectedOnLight = Color(0xFF388E3C);
  static const connectingOnLight = Color(0xFFE65100);
  static const connectedOnDark = Colors.green;
  static const cloudOnLight = Color(0xFF1976D2);
  static const cloudOnDark = Colors.blue;
  static const connectingOnDark = Colors.orange;
  static const offline = Colors.red;
}

abstract final class SisSizes {
  static const double radiusTag = 8;
  static const double radiusInput = 14;
  static const double radiusCard = 18;
  static const double radiusBubble = 18;
  static const double radiusBubbleTail = 6;
  static const double radiusToast = 16;
  static const double radiusButton = 26;
  static const double radiusSheet = 28;

  static const double buttonHeight = 52;
  static const double inputHeight = 56;
  static const double tabBarHeight = 68;
  static const double avatarList = 52;
  static const double avatarHeader = 40;
  static const double avatarProfile = 104;

  static const double textTitleLarge = 28;
  static const double textTitlePage = 22;
  static const double textTitleSection = 18;
  static const double textName = 16;
  static const double textBody = 16;
  static const double textBodySecondary = 14;
  static const double textCaption = 12;
  static const double textButton = 16;
  static const double textTab = 11;
}
