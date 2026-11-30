import 'dart:ui' show PlatformDispatcher;

import 'strings_es.dart';
import 'strings_hi.dart';

/// App translations.
///
/// The English text is the key, so code stays readable and a missing
/// translation simply shows English. Placeholders look like `{name}`.
/// test/l10n_test.dart checks that every text in the code is translated
/// and that placeholders match.
abstract final class AppStrings {
  /// Languages offered in Settings, by code.
  static const languages = {'en': 'English', 'hi': 'हिन्दी', 'es': 'Español'};

  static const _catalogs = <String, Map<String, String>>{
    'hi': hindi,
    'es': spanish,
  };

  static String _code = 'en';

  /// The language in use.
  static String get code => _code;

  /// The language for the setting [choice]: 'system' follows the device.
  static String resolve(String choice) {
    final c = choice == 'system'
        ? PlatformDispatcher.instance.locale.languageCode
        : choice;
    return languages.containsKey(c) ? c : 'en';
  }

  /// Switches the language. Returns true if it changed.
  static bool use(String choice) {
    final c = resolve(choice);
    if (c == _code) return false;
    _code = c;
    return true;
  }

  /// The translation catalog for [code], for tests.
  static Map<String, String> catalog(String code) =>
      _catalogs[code] ?? const {};

  static String translate(String english) =>
      _catalogs[_code]?[english] ?? english;
}

/// Translates [english] into the app language and fills in `{placeholders}`
/// from [args].
String tr(String english, [Map<String, Object?> args = const {}]) {
  var s = AppStrings.translate(english);
  for (final e in args.entries) {
    s = s.replaceAll('{${e.key}}', '${e.value}');
  }
  return s;
}

/// Marks text that is created in English (e.g. sent to the other device or
/// stored) and translated later, where it's shown, with [tr].
String msg(String english) => english;
