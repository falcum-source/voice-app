// Writes lib/l10n/flutter_dates.dart: the names of months and days and the date patterns of the app's languages, out of
// the hundred that Flutter has. test/flutter_texts_test.dart says when Flutter's have changed, or a language is new:
//   cd app && dart run tool/flutter_dates.dart
import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:flutter_localizations/src/l10n/generated_date_localizations.dart' as flutter;

// As Flutter falls back: Brazilian Portuguese has Flutter's "pt". en_US is what intl takes when no language is given.
const languages = ['de', 'en', 'en_US', 'es', 'fr', 'it', 'nl', 'pt', 'tr'];

void main() {
  final out = StringBuffer('''
// Made by tool/flutter_dates.dart from Flutter's own list. Don't edit it: run that again.
// ignore_for_file: depend_on_referenced_packages
import 'package:intl/date_symbols.dart';

final flutterDates = <String, (DateSymbols, Map<String, String>)>{
''');
  String text(Object? value) => switch (value) {
    String() => value.contains("'") ? '"$value"' : "'$value'",
    List() => 'const [${value.map(text).join(', ')}]',
    _ => jsonEncode(value),
  };
  for (final language in languages) {
    out.writeln("  '$language': (");
    out.writeln('    DateSymbols(');
    flutter.dateSymbols[language]!.serializeToMap().forEach((name, value) {
      if (value != null) out.writeln('      $name: ${text(value)},');
    });
    out.writeln('    ),');
    out.writeln('    const {');
    flutter.datePatterns[language]!.forEach((name, value) => out.writeln('      ${text(name)}: ${text(value)},'));
    out.writeln('    },');
    out.writeln('  ),');
  }
  out.writeln('};');
  File.fromUri(Platform.script.resolve('../lib/l10n/flutter_dates.dart')).writeAsStringSync('$out');
}
