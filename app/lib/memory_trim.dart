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
import 'device_heat.dart';
import 'pictures.dart';
import 'voice_messages.dart';
import 'ui/link_card.dart';

class MemoryTrim with WidgetsBindingObserver {
  MemoryTrim._();
  static final _instance = MemoryTrim._();
  static bool _started = false;
  Timer? _away;
  Timer? _recovery;
  bool _background = false;

  /// Active video controllers listen only while holding a decoder.
  static final trimRequests = ValueNotifier<int>(0);
  static bool get constrained => _instance._background || _instance._recovery != null || DeviceHeat.hot;

  static void _budget() {
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSizeBytes = (_instance._background ? 8 : constrained ? 20 : 40) << 20;
    Pictures.instance.setConstrained(constrained);
  }

  static void start() {
    if (kIsWeb || _started) return;
    if (defaultTargetPlatform != TargetPlatform.iOS && defaultTargetPlatform != TargetPlatform.android) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_instance);
    DeviceHeat.state.addListener(_budget);
    _budget();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_background) return;
      _away ??= Timer(const Duration(seconds: 20), () {
        _away = null;
        _background = true;
        _budget();
        PaintingBinding.instance.imageCache.clear();
        ChatCache.trimMemory();
        trimRequests.value++;
      });
    } else {
      _away?.cancel();
      _away = null;
      if (_background) {
        _background = false;
        _budget();
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    _recovery?.cancel();
    _recovery = Timer(const Duration(minutes: 1), () {
      _recovery = null;
      _budget();
    });
    _budget();
    trimRequests.value++;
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
