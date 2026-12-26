/// [text] in capitals by the rules of [languageCode] (the app language, such
/// as `AppLocalizations.localeName`). Dart's toUpperCase() knows no language:
/// in Turkish it turns "i" into "I", where the capital is "İ".
String upperCaseIn(String languageCode, String text) =>
    (languageCode == 'tr' ? text.replaceAll('i', 'İ') : text).toUpperCase();
