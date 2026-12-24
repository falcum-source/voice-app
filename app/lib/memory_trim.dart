// Trim unused media after prolonged backgrounding or a memory warning.
// On Windows a fully covered window counts as hidden, but losing focus alone does not. The website does less, once its
// tab has been out of view for a while.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'avatars.dart';
import 'banners.dart';
import 'chat.dart';
import 'device_heat.dart';
import 'graphics_cache.dart';
import 'pictures.dart';
import 'voice_messages.dart';
import 'ui/card_styles.dart' show trimCardLayers;
import 'ui/custom_emoji.dart' show iconPictures;
import 'ui/glow_picture.dart' show trimGlowPicture;
import 'ui/link_card.dart';
import 'ui/small_picture.dart' show trimHiddenPreviews;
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

  /// The website's tab has been out of view for the same time. Not [hidden]: that also holds back fetching ahead
  /// ([constrained]).
  static final siteAway = ValueNotifier(false);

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
    trimHiddenPreviews();
  }

  /// How many bytes of moving previews out of view may stay decoded (see small_picture.dart). On phones enough for the
  /// GIFs of the last two chats or so: going back to one shows them at once, not empty places that fill up.
  static int get hiddenPreviews => (_WebsiteTrim.away ? 0 : constrained ? 6 : _WebsiteTrim.on ? 16 : 32) << 20;

  static void start() {
    if (_started) return;
    if (kIsWeb) {
      _started = true;
      startWebsite();
      return;
    }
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

  /// The website's own part (see [_WebsiteTrim]).
  @visibleForTesting
  static WidgetsBindingObserver startWebsite() {
    _WebsiteTrim.on = true;
    final trim = _WebsiteTrim();
    WidgetsBinding.instance.addObserver(trim);
    return trim;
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

/// The website's tab out of view for a while: only what costs no new download is let go, as a browser keeps none of the
/// app's pictures on the device. Not [MemoryTrim.constrained], which also holds back fetching ahead.
class _WebsiteTrim with WidgetsBindingObserver {
  static bool on = false, away = false;
  Timer? _soon;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      if (!away) _soon ??= Timer(const Duration(seconds: 20), () => _set(true));
    } else {
      _soon?.cancel();
      _soon = null;
      if (away) _set(false);
    }
  }

  void _set(bool hidden) {
    _soon = null;
    away = hidden;
    GraphicsCache.siteAway(hidden);
    // The ones on screen are the newest, so they stay and nothing flashes or starts over on coming back.
    PaintingBinding.instance.imageCache.maximumSizeBytes = (hidden ? 8 : 40) << 20;
    trimHiddenPreviews();
    if (!hidden) {
      MemoryTrim.siteAway.value = false;
      return;
    }
    trimCardLayers();
    ChatCache.trimMemory();
    // Only after the frame below: that may still put a video on the page that was on its way there, and it would count
    // as seen.
    WidgetsBinding.instance.addPostFrameCallback((_) => MemoryTrim.siteAway.value = away);
    // The picture cache and the drawing's only free what they let go with the next frame, and a hidden tab doesn't draw
    // one by itself.
    WidgetsBinding.instance.scheduleWarmUpFrame();
  }
}
