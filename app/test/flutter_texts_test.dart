// lib/l10n/flutter_texts.dart has to give exactly what Flutter's own delegates give in the app's languages.
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:destinova/l10n/flutter_dates.dart';
import 'package:destinova/l10n/flutter_texts.dart';
import 'package:destinova/l10n/language.dart';
import 'package:flutter/foundation.dart';
// ignore: implementation_imports
import 'package:flutter_localizations/src/l10n/generated_date_localizations.dart' as flutter;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The texts a delegate gives. At once: the first frame doesn't wait for a language.
T load<T>(List<LocalizationsDelegate<dynamic>> delegates, Locale locale) {
  final delegate = delegates.whereType<LocalizationsDelegate<T>>().single;
  expect(delegate.isSupported(locale), isTrue);
  T? texts;
  delegate.load(locale).then((loaded) => texts = loaded);
  return texts as T;
}

final days = [
  for (var month = 1; month <= 12; month++) DateTime(2026, month, month * 2),
  for (var day = 1; day <= 7; day++) DateTime(2027, 2, day),
];

/// Everything that is worked out from a language's dates, numbers and plurals. The other texts are fixed in the class.
List<Object?> material(MaterialLocalizations texts) => [
  texts.runtimeType,
  texts.firstDayOfWeekIndex,
  texts.narrowWeekdays,
  for (final day in days) ...[
    texts.formatYear(day),
    texts.formatCompactDate(day),
    texts.formatShortDate(day),
    texts.formatMediumDate(day),
    texts.formatFullDate(day),
    texts.formatMonthYear(day),
    texts.formatShortMonthDay(day),
    texts.parseCompactDate(texts.formatCompactDate(day)),
  ],
  for (final hours24 in [false, true]) ...[
    texts.timeOfDayFormat(alwaysUse24HourFormat: hours24),
    for (final (hour, minute) in [(0, 0), (9, 5), (12, 30), (23, 59)]) ...[
      texts.formatHour(TimeOfDay(hour: hour, minute: minute), alwaysUse24HourFormat: hours24),
      texts.formatMinute(TimeOfDay(hour: hour, minute: minute)),
      texts.formatTimeOfDay(TimeOfDay(hour: hour, minute: minute), alwaysUse24HourFormat: hours24),
    ],
  ],
  for (final number in [0, 1, 2, 5, 21, 1234567]) ...[
    texts.formatDecimal(number),
    texts.selectedRowCountTitle(number),
    texts.licensesPackageDetailText(number),
    texts.remainingTextFieldCharacterCount(number),
    texts.pageRowsInfoTitle(1, number, 1234567, false),
  ],
  texts.tabLabel(tabIndex: 1, tabCount: 1234),
  texts.aboutListTileTitle('Destinova'),
  texts.okButtonLabel,
  texts.datePickerHelpText,
];

List<Object?> cupertino(CupertinoLocalizations texts) => [
  texts.runtimeType,
  texts.datePickerDateOrder,
  texts.datePickerDateTimeOrder,
  for (final day in days) texts.datePickerMediumDate(day),
  for (var month = 1; month <= 12; month++) ...[
    texts.datePickerMonth(month),
    texts.datePickerStandaloneMonth(month),
  ],
  for (final number in [0, 1, 2, 5, 9, 21, 23]) ...[
    texts.datePickerYear(2000 + number),
    texts.datePickerDayOfMonth(number + 1),
    texts.datePickerDayOfMonth(number + 1, number % 7 + 1),
    texts.datePickerHour(number),
    texts.datePickerHourSemanticsLabel(number),
    texts.datePickerMinute(number),
    texts.datePickerMinuteSemanticsLabel(number),
    texts.timerPickerHour(number),
    texts.timerPickerMinute(number),
    texts.timerPickerSecond(number),
    texts.timerPickerHourLabel(number),
    texts.timerPickerMinuteLabel(number),
    texts.timerPickerSecondLabel(number),
  ],
  texts.tabSemanticsLabel(tabIndex: 1, tabCount: 12),
  texts.copyButtonLabel,
];

void main() {
  test('dates, numbers and texts are the ones Flutter gives in every language', () {
    // All of ours first: loading Flutter's puts its dates in the place of ours.
    final ours = {
      for (final locale in AppLanguage.names.keys)
        locale: (
          material(load(localizationsDelegates, locale)),
          cupertino(load(localizationsDelegates, locale)),
          load<WidgetsLocalizations>(localizationsDelegates, locale),
        ),
    };
    expect(ours, hasLength(8));
    expect(ours[const Locale('pt', 'BR')]!.$1, contains('quarta-feira, 4 de fevereiro de 2026'));
    expect(ours[const Locale('de')]!.$1, contains('1.234.567'));
    for (final locale in ours.keys) {
      expect(ours[locale]!.$1, material(load(GlobalMaterialLocalizations.delegates, locale)), reason: '$locale');
      expect(ours[locale]!.$2, cupertino(load(GlobalMaterialLocalizations.delegates, locale)), reason: '$locale');
      // (The same class is the same texts: they're fixed in it.)
      final widgets = load<WidgetsLocalizations>(GlobalMaterialLocalizations.delegates, locale);
      expect(ours[locale]!.$3.runtimeType, widgets.runtimeType, reason: '$locale');
    }
  });

  test('the copied dates are still the ones Flutter has', () {
    const again = 'run: dart run tool/flutter_dates.dart';
    for (final MapEntry(key: name, value: dates) in flutterDates.entries) {
      expect(dates.$1.serializeToMap(), flutter.dateSymbols[name]!.serializeToMap(), reason: '$name, $again');
      expect(dates.$2, flutter.datePatterns[name], reason: '$name, $again');
    }
    // A language Flutter has its own dates for is in the list with them.
    for (final locale in AppLanguage.names.keys) {
      final name = flutter.dateSymbols.containsKey('$locale') ? '$locale' : locale.languageCode;
      expect(flutterDates, contains(name), reason: again);
    }
  });

  test('a language is made once, and others are not taken', () {
    for (final delegate in localizationsDelegates.skip(1)) {
      const german = Locale('de');
      expect(delegate.load(german), same(delegate.load(german)));
      expect(delegate.load(german), isA<SynchronousFuture<dynamic>>());
      expect(delegate.isSupported(const Locale('ja')), isFalse);
      expect(delegate.shouldReload(delegate as dynamic), isFalse);
    }
  });

  // One mention is enough to put all of Flutter's languages back in the download.
  test('nothing in the app uses the delegates with every language', () {
    final all = RegExp(r'Global(Material|Cupertino|Widgets)Localizations\s*\.|AppLocalizations\s*\.\s*localizationsDelegates');
    final uses = [
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') && !file.path.replaceAll(r'\', '/').contains('/l10n/generated/'))
          for (final line in file.readAsLinesSync())
            if (!line.trimLeft().startsWith('//') && all.hasMatch(line)) '${file.path}: $line',
    ];
    expect(uses, isEmpty);
  });
}
