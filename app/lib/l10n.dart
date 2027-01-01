// Texts in the language of the user. The code contains the English ones, l10n_it.dart the translations.
import 'dart:ui';
import 'l10n_it.dart';

const languages = {'en': 'English', 'it': 'Italiano'};

/// The language in use: the chosen one, or the one of the system if it is among [languages], or English.
String language = _pick(null);

void useLanguage(String? chosen) => language = _pick(chosen);

String _pick(String? chosen) {
  final wanted = chosen ?? PlatformDispatcher.instance.locale.languageCode;
  return languages.containsKey(wanted) ? wanted : 'en';
}

/// [text] translated, with the {names} replaced by [values].
String tr(String text, [Map<String, Object?> values = const {}]) {
  var out = language == 'it' ? italian[text] ?? text : text;
  if (values.isEmpty) return out;
  return out.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => values.containsKey(m[1]) ? '${values[m[1]]}' : m[0]!);
}

/// A number with [decimals] digits, with the decimal mark of the language.
String number(num v, int decimals) {
  final s = v.toStringAsFixed(decimals);
  return language == 'it' ? s.replaceAll('.', ',') : s;
}
