import 'dart:ui' show PlatformDispatcher;

import 'api.dart';
import 'chat.dart';
import 'e2ee.dart';

/// The language messages are translated into: this device's (the browser's on the website), as the server takes it.
String translateTarget() {
  final locale = PlatformDispatcher.instance.locale;
  final code = locale.languageCode.toLowerCase();
  if (code.isEmpty || code == 'und') return 'en';
  if (code == 'zh') {
    final traditional = locale.scriptCode == 'Hant' || const {'TW', 'HK', 'MO'}.contains(locale.countryCode);
    return traditional ? 'zh-TW' : 'zh-CN';
  }
  return code;
}

/// Whether "Translate" is offered in [chat]: in server channels, and in DMs and group chats only while their messages
/// aren't end-to-end encrypted (translating sends the words to the server and on to Google).
bool canTranslateIn(ChannelChat chat) =>
    chat.isServer || chat.api.e2ee.security[chat.chatId] == ChatSecurity.waitingForOthers;

final _letter = RegExp(r'\p{L}', unicode: true);

/// Whether [message] has words to translate (not only emoji, a link card or a notice).
bool hasWordsToTranslate(ChatMessage message) =>
    !message.deleted &&
    message.kind == null &&
    message.poll == null &&
    message.text.trim().isNotEmpty &&
    message.text != unreadableText &&
    _letter.hasMatch(message.text);

/// A language's name in English for "Translated from …"; its code when it isn't one of these.
String languageName(String? code) {
  if (code == null || code.isEmpty) return 'another language';
  final base = code.toLowerCase();
  return _names[base] ?? _names[base.split('-').first] ?? code.toUpperCase();
}

const _names = {
  'af': 'Afrikaans', 'ar': 'Arabic', 'az': 'Azerbaijani', 'be': 'Belarusian', 'bg': 'Bulgarian', 'bn': 'Bengali',
  'bs': 'Bosnian', 'ca': 'Catalan', 'cs': 'Czech', 'cy': 'Welsh', 'da': 'Danish', 'de': 'German', 'el': 'Greek',
  'en': 'English', 'eo': 'Esperanto', 'es': 'Spanish', 'et': 'Estonian', 'eu': 'Basque', 'fa': 'Persian',
  'fi': 'Finnish', 'fil': 'Filipino', 'tl': 'Filipino', 'fr': 'French', 'ga': 'Irish', 'gl': 'Galician',
  'gu': 'Gujarati', 'he': 'Hebrew', 'iw': 'Hebrew', 'hi': 'Hindi', 'hr': 'Croatian', 'hu': 'Hungarian',
  'hy': 'Armenian', 'id': 'Indonesian', 'is': 'Icelandic', 'it': 'Italian', 'ja': 'Japanese', 'ka': 'Georgian',
  'kk': 'Kazakh', 'km': 'Khmer', 'kn': 'Kannada', 'ko': 'Korean', 'ku': 'Kurdish', 'ky': 'Kyrgyz', 'la': 'Latin',
  'lb': 'Luxembourgish', 'lt': 'Lithuanian', 'lv': 'Latvian', 'mk': 'Macedonian', 'ml': 'Malayalam',
  'mn': 'Mongolian', 'mr': 'Marathi', 'ms': 'Malay', 'mt': 'Maltese', 'my': 'Burmese', 'ne': 'Nepali', 'nl': 'Dutch',
  'no': 'Norwegian', 'nb': 'Norwegian', 'pa': 'Punjabi', 'pl': 'Polish', 'ps': 'Pashto', 'pt': 'Portuguese',
  'ro': 'Romanian', 'ru': 'Russian', 'si': 'Sinhala', 'sk': 'Slovak', 'sl': 'Slovenian', 'so': 'Somali',
  'sq': 'Albanian', 'sr': 'Serbian', 'sv': 'Swedish', 'sw': 'Swahili', 'ta': 'Tamil', 'te': 'Telugu', 'tg': 'Tajik',
  'th': 'Thai', 'tk': 'Turkmen', 'tr': 'Turkish', 'uk': 'Ukrainian', 'ur': 'Urdu', 'uz': 'Uzbek',
  'vi': 'Vietnamese', 'yi': 'Yiddish', 'zh': 'Chinese', 'zh-cn': 'Chinese', 'zh-tw': 'Chinese (Traditional)',
};
