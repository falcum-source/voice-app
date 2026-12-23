// Trim unused media after prolonged backgrounding or a memory warning.
// On Windows a fully covered window counts as hidden, but losing focus alone does not.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'avatars.dart';
import 'banners.dart';
import 'chat.dart';
import 'device_heat.dart';
import 'pictures.dart';
import 'voice_messages.dart';
import 'ui/card_styles.dart' show trimCardLayers;
import 'ui/custom_emoji.dart' show iconPictures;
import 'ui/glow_picture.dart' show trimGlowPicture;
import 'ui/link_card.dart';
import 'ui/window_active.dart' show windowShown;

class MemoryTrim with WidgetsBindingObserver {
  MemoryTrim._();
  static final _instance = MemoryTrim._();
  static bool _started = false;
  Timer? _away;
  Timer? _recovery;
  static final _background = ValueNotifier(false);

  /// True only after the window has been out of view for the full grace period.
  static ValueListenable<bool> get hidden => _background;

  /// Active video controllers listen only while holding a decoder.
  static final trimRequests = ValueNotifier<int>(0);
  static bool get constrained => _background.value || _instance._recovery != null || DeviceHeat.hot;

  static bool get _windows => defaultTargetPlatform == TargetPlatform.windows;

  static void _budget() {
    final cache = PaintingBinding.instance.imageCache;
    final normalMiB = _windows ? 24 : 40;
    if (_windows) {
      // Each MemoryImage cache key also keeps its source bytes.
      cache.maximumSize = constrained ? 80 : 256;
      iconPictures.setConstrained(constrained);
      Banners.instance.setConstrained(constrained);
      LinkCards.instance.setConstrained(constrained);
    }
    cache.maximumSizeBytes = (_background.value ? 8 : constrained ? 20 : normalMiB) << 20;
    Pictures.instance.setConstrained(constrained);
  }

  static void start() {
    if (kIsWeb || _started) return;
    if (!_windows && defaultTargetPlatform != TargetPlatform.iOS && defaultTargetPlatform != TargetPlatform.android) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_instance);
    if (_windows) {
      windowShown.addListener(_visibilityChanged);
      _visibilityChanged();
    } else {
      DeviceHeat.state.addListener(_budget);
    }
    _budget();
  }

  static void _visibilityChanged() => _instance._setAway(!windowShown.value);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_windows) _setAway(state == AppLifecycleState.paused || state == AppLifecycleState.hidden);
  }

  void _setAway(bool away) {
    if (away) {
      if (_background.value) return;
      _away ??= Timer(const Duration(seconds: 20), () {
        _away = null;
        _background.value = true;
        _budget();
        // On desktop, lowering the limit already evicts older images. Keep
        // recent decodes warm for a quick return from another window.
        if (_windows) {
          Avatars.instance.forgetUnused();
        } else {
          PaintingBinding.instance.imageCache.clear();
        }
        trimCardLayers();
        trimGlowPicture();
        ChatCache.trimMemory();
        trimRequests.value++;
      });
    } else {
      _away?.cancel();
      _away = null;
      if (_background.value) {
        _background.value = false;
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
    trimCardLayers();
    trimGlowPicture();
    ChatCache.trimMemory();
    Avatars.instance.forgetUnused();
    _releaseDownloads();
  }

  void _releaseDownloads() {
    Banners.instance.forgetPictures();
    VoicePlayer.instance.forgetDownloads();
    Pictures.instance.forget();
    iconPictures.clear();
    LinkCards.instance.forgetPictures();
  }
}
