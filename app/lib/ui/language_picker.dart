import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import 'theme.dart';

/// Use each language's own name so switching back never requires reading the
/// current language. Dismissing the dialog leaves the preference untouched.
class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key, this.compact = false});

  final bool compact;

  Future<void> _choose(BuildContext context) async {
    final language = AppLanguage.instance;
    await showAppDialog<void>(
      context: context,
      builder: (context) {
        Widget option(Locale? locale, String name) => ListTile(
          title: Text(name),
          selected: language.value == locale,
          trailing: language.value == locale ? const Icon(Icons.check) : null,
          onTap: () async {
            Navigator.pop(context);
            await language.select(locale);
          },
        );

        return SimpleDialog(
          title: Text(context.l10n.language),
          children: [
            option(null, context.l10n.deviceLanguage),
            for (final entry in AppLanguage.names.entries) option(entry.key, entry.value),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    if (compact) {
      return TextButton.icon(
        onPressed: () => _choose(context),
        icon: const Icon(Icons.language, size: 18),
        label: Text(strings.language),
      );
    }
    return ValueListenableBuilder<Locale?>(
      valueListenable: AppLanguage.instance,
      builder: (context, locale, _) => ListTile(
        leading: const Icon(Icons.language),
        title: Text(strings.language),
        subtitle: Text(AppLanguage.names[locale] ?? strings.deviceLanguage),
        trailing: const Icon(Icons.chevron_right, color: mutedText),
        onTap: () => _choose(context),
      ),
    );
  }
}
