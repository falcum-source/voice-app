// iPhone, iPad and Android: memory given back when it isn't needed. On a phone everything the app holds (the
// graphics too) counts against it, and iOS closes apps in the background that hold a lot.
//
// - In the background for 20 s: the decoded pictures that aren't on screen are let go (Flutter keeps up to 40 MB of
//   them for when they show again; they're decoded again from the files kept, which is quick).
// - When iOS or Android says memory is low: those, and the picture files kept too (they download again when shown).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'avatars.dart';
import 'banners.dart';
import 'chat.dart';
import 'pictures.dart';
import 'voice_messages.dart';
import 'ui/link_card.dart';

class MemoryTrim with WidgetsBindingObserver {
  MemoryTrim._();
  static final _instance = MemoryTrim._();
  static bool _started = false;
  Timer? _away;

  static void start() {
    if (kIsWeb || _started) return;
    if (defaultTargetPlatform != TargetPlatform.iOS && defaultTargetPlatform != TargetPlatform.android) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_instance);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _away?.cancel();
    _away = null;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _away = Timer(const Duration(seconds: 20), () {
        PaintingBinding.instance.imageCache.clear();
        Pictures.instance.trimBackground();
      });
    }
  }

  @override
  void didHaveMemoryPressure() {
    // Flutter's own binding empties the decoded pictures already; the files the app keeps go too.
    PaintingBinding.instance.imageCache.clear();
    ChatCache.trimMemory();
    Avatars.instance.forgetUnused();
    Banners.instance.forgetPictures();
    VoicePlayer.instance.forgetDownloads();
    Pictures.instance.forget();
    LinkCards.instance.forgetPictures();
  }
}
