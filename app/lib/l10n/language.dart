import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generated/app_localizations.dart';

export 'generated/app_localizations.dart' show AppLocalizations;

/// Null follows the device, including changes while Destinova is running.
/// Store BCP 47 tags, never display labels or positions in the list.
class AppLanguage extends ValueNotifier<Locale?> {
  AppLanguage._() : super(null);
  static final instance = AppLanguage._();
  static const _key = 'interfaceLanguage';

  static final names = Map<Locale, String>.unmodifiable({
    const Locale('en'): 'English',
    const Locale('pt', 'BR'): 'Português (Brasil)',
    const Locale('tr'): 'Türkçe',
    const Locale('fr'): 'Français',
    const Locale('nl'): 'Nederlands',
    const Locale('de'): 'Deutsch',
    const Locale('es'): 'Español',
    const Locale('it'): 'Italiano',
  });

  void load(SharedPreferences preferences) {
    final tag = preferences.get(_key);
    value = names.keys.where((locale) => locale.toLanguageTag() == tag).firstOrNull;
  }

  Future<void> select(Locale? locale) async {
    final preferences = await SharedPreferences.getInstance();
    value = locale;
    if (locale == null) {
      await preferences.remove(_key);
    } else {
      await preferences.setString(_key, locale.toLanguageTag());
    }
  }
}

final englishStrings = lookupAppLocalizations(const Locale('en'));

/// The app's language where there's no context, such as a notification: resolved the way MaterialApp does.
AppLocalizations get currentStrings => lookupAppLocalizations(
  AppLanguage.instance.value ??
      basicLocaleListResolution(WidgetsBinding.instance.platformDispatcher.locales, AppLanguage.names.keys),
);

extension LocalizedContext on BuildContext {
  // Standalone widget hosts without the app delegate use English.
  AppLocalizations get l10n => AppLocalizations.of(this) ?? englishStrings;
}
