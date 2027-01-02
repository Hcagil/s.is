import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/upper_case.dart';

import '../support/l10n.dart';

void main() {
  test('Turkish: i becomes İ, ı becomes I', () {
    expect(upperCaseIn('tr', 'Sabitlenenler'), 'SABİTLENENLER');
    expect(upperCaseIn('tr', 'ışık İyi IĞ çöşü'), 'IŞIK İYİ IĞ ÇÖŞÜ');
  });

  test('English: i becomes I', () {
    expect(upperCaseIn('en', 'Pinned'), 'PINNED');
  });

  test('takes the language from AppLocalizations', () {
    expect(
      upperCaseIn(l10nTr.localeName, l10nTr.findNotOnSis),
      "HENÜZ SIS'TE DEĞİL",
    );
    expect(
      upperCaseIn(l10nEn.localeName, l10nEn.findNotOnSis),
      'NOT ON SIS YET',
    );
  });
}
