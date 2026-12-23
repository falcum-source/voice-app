import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show WidgetsLocalizationDe, WidgetsLocalizationEn, WidgetsLocalizationEs, WidgetsLocalizationFr,
        WidgetsLocalizationIt, WidgetsLocalizationNl, WidgetsLocalizationPt, WidgetsLocalizationTr;
// ignore: depend_on_referenced_packages
import 'package:intl/date_symbol_data_custom.dart';
// ignore: depend_on_referenced_packages
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'flutter_dates.dart';
import 'language.dart';

/// The app's texts and Flutter's own (copy and paste, tooltips, date pickers) for a MaterialApp.
///
/// Not AppLocalizations.localizationsDelegates: Flutter's delegates come with about a hundred languages, and every one of
/// them ends up in the website's download and in each app. These know the languages of [AppLanguage] alone and give
/// exactly what Flutter's give (test/flutter_texts_test.dart).
const localizationsDelegates = <LocalizationsDelegate<dynamic>>[
  AppLocalizations.delegate,
  _FlutterTexts<CupertinoLocalizations>(_cupertino),
  _FlutterTexts<MaterialLocalizations>(_material),
  _FlutterTexts<WidgetsLocalizations>(_widgets),
];

class _FlutterTexts<T> extends LocalizationsDelegate<T> {
  const _FlutterTexts(this.make);
  final T Function(Locale locale) make;
  static final _made = <(Type, Locale), Future<Object?>>{};
  static bool _datesLoaded = false;

  @override
  bool isSupported(Locale locale) => AppLanguage.names.keys.any((one) => one.languageCode == locale.languageCode);

  // Synchronous, like Flutter's: the first frame doesn't wait for it.
  @override
  Future<T> load(Locale locale) => _made.putIfAbsent((T, locale), () {
    if (!_datesLoaded) {
      flutterDates.forEach((name, dates) {
        initializeDateFormattingCustom(locale: name, symbols: dates.$1, patterns: dates.$2);
      });
      _datesLoaded = true;
    }
    return SynchronousFuture<T>(make(locale));
  }) as Future<T>;

  @override
  bool shouldReload(_FlutterTexts<T> old) => false;
}

/// Dates and numbers are written as in the exact language ("pt_BR") where there is one, else as in "pt".
String _dates(Locale locale) =>
    DateFormat.localeExists(locale.toString()) ? locale.toString() : locale.languageCode;
String _numbers(Locale locale) =>
    NumberFormat.localeExists(locale.toString()) ? locale.toString() : locale.languageCode;

MaterialLocalizations _material(Locale locale) {
  final dates = _dates(locale), numbers = _numbers(locale);
  final texts = switch (locale.languageCode) {
    'de' => MaterialLocalizationDe.new,
    'es' => MaterialLocalizationEs.new,
    'fr' => MaterialLocalizationFr.new,
    'it' => MaterialLocalizationIt.new,
    'nl' => MaterialLocalizationNl.new,
    'pt' => MaterialLocalizationPt.new,
    'tr' => MaterialLocalizationTr.new,
    _ => MaterialLocalizationEn.new,
  };
  return texts(
    fullYearFormat: DateFormat.y(dates),
    compactDateFormat: DateFormat.yMd(dates),
    shortDateFormat: DateFormat.yMMMd(dates),
    mediumDateFormat: DateFormat.MMMEd(dates),
    longDateFormat: DateFormat.yMMMMEEEEd(dates),
    yearMonthFormat: DateFormat.yMMMM(dates),
    shortMonthDayFormat: DateFormat.MMMd(dates),
    decimalFormat: NumberFormat.decimalPattern(numbers),
    twoDigitZeroPaddedFormat: NumberFormat('00', numbers),
  );
}

CupertinoLocalizations _cupertino(Locale locale) {
  final dates = _dates(locale);
  final texts = switch (locale.languageCode) {
    'de' => CupertinoLocalizationDe.new,
    'es' => CupertinoLocalizationEs.new,
    'fr' => CupertinoLocalizationFr.new,
    'it' => CupertinoLocalizationIt.new,
    'nl' => CupertinoLocalizationNl.new,
    'pt' => CupertinoLocalizationPt.new,
    'tr' => CupertinoLocalizationTr.new,
    _ => CupertinoLocalizationEn.new,
  };
  return texts(
    fullYearFormat: DateFormat.y(dates),
    dayFormat: DateFormat.d(dates),
    weekdayFormat: DateFormat.E(dates),
    mediumDateFormat: DateFormat.MMMEd(dates),
    singleDigitHourFormat: DateFormat('HH', dates),
    singleDigitMinuteFormat: DateFormat.m(dates),
    doubleDigitMinuteFormat: DateFormat('mm', dates),
    singleDigitSecondFormat: DateFormat.s(dates),
    decimalFormat: NumberFormat.decimalPattern(dates),
  );
}

WidgetsLocalizations _widgets(Locale locale) => switch (locale.languageCode) {
  'de' => const WidgetsLocalizationDe(),
  'es' => const WidgetsLocalizationEs(),
  'fr' => const WidgetsLocalizationFr(),
  'it' => const WidgetsLocalizationIt(),
  'nl' => const WidgetsLocalizationNl(),
  'pt' => const WidgetsLocalizationPt(),
  'tr' => const WidgetsLocalizationTr(),
  _ => const WidgetsLocalizationEn(),
};
