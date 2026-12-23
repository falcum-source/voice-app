import 'dart:async';

import 'api.dart';
import 'banners.dart';
import 'com.dart' show ComCard;

typedef _CardKey = (String, String?);

/// Short-lived snapshots for one signed-in viewer. Server join dates and
/// mutuals must never carry over to another context.
class ProfileCards {
  ProfileCards(this.api, this._viewer);

  final Api api;
  final (String?, bool) Function() _viewer;
  final _recent = <_CardKey, (DateTime, Profile)>{};
  final _loading = <_CardKey, Future<Profile>>{};
  Object? _scope;

  ProfileLook? _myLook;
  ProfileLook? get myLook {
    _checkSession();
    return _myLook;
  }

  ComCard? _myComCard;

  /// Your separate player card in COM; null while COM shows your profile's card.
  ComCard? get myComCard {
    _checkSession();
    return _myComCard;
  }

  set myComCard(ComCard? card) {
    _checkSession();
    _myComCard = card;
    _invalidateMine();
  }

  String? _myComBanner;

  /// The banner you picked for your COM profile; null leaves it to the app.
  String? get myComBanner {
    _checkSession();
    return _myComBanner;
  }

  set myComBanner(String? banner) {
    _checkSession();
    _myComBanner = banner;
    _invalidateMine();
  }

  /// How your own card looks in COM.
  ProfileLook? get myComLook => myLook?.inCom(myComCard);

  // Settings sync includes the look even when only a notification or
  // layout setting changed. Keep the full card and any fetch in progress.
  void syncLook(ProfileLook look) {
    final old = myLook;
    if (old != null &&
        old.bio == look.bio &&
        old.banner == look.banner &&
        old.bannerColor == look.bannerColor &&
        old.cardStyle == look.cardStyle &&
        old.keepBannerEffect == look.keepBannerEffect) {
      return;
    }
    myLook = look;
  }

  set myLook(ProfileLook look) {
    _checkSession();
    _myLook = look;
    _invalidateMine();
  }

  /// Complete the change even if the user closed the card while the request was in flight.
  Future<void> setGameHistory(bool enabled) async {
    await api.setGameHistory(enabled);
    _checkSession();
    _invalidateMine();
  }

  // Your look and history apply to the cards opened from every server and DM.
  void _invalidateMine() {
    final id = _viewer().$1;
    _recent.removeWhere((key, _) => key.$1 == id);
    _loading.removeWhere((key, _) => key.$1 == id);
  }

  void clear() {
    _myLook = null;
    _myComCard = null;
    _myComBanner = null;
    _scope = null;
    invalidate();
  }

  void invalidate() {
    _recent.clear();
    _loading.clear();
  }

  Object get _session => (api.baseUrl, api.token, _viewer());

  void _checkSession() {
    if (_scope != _session) {
      clear();
      _scope = _session;
    }
  }

  Profile? peek(String id, String? server) {
    _checkSession();
    final key = (id, server);
    final entry = _recent.remove(key);
    if (entry == null || DateTime.now().difference(entry.$1) > const Duration(minutes: 1)) return null;
    _recent[key] = entry;
    return entry.$2;
  }

  // A cancelled gesture should neither surface an error nor leave a spinner.
  void prepare(String id, String? server) {
    if (peek(id, server) != null) return;
    load(id, server).then((card) {
      final version = card.look.banner, width = Banners.instance.cardWidth;
      if (version != null && width != null) unawaited(Banners.instance.of(id, version, width));
    }).ignore();
  }

  Future<Profile> load(String id, String? server, {bool force = false}) {
    _checkSession();
    final key = (id, server);
    if (!force) {
      final pending = _loading[key];
      if (pending != null) return pending;
      final entry = _recent[key];
      // A press can finish fetching before the route builds.
      if (entry != null && DateTime.now().difference(entry.$1) < const Duration(seconds: 2)) {
        return Future.value(entry.$2);
      }
    }
    late final Future<Profile> request;
    request = api
        .profile(id, serverId: server)
        .then(
          (card) {
            if (_loading[key] == request && _scope == _session) {
              if (id == _viewer().$1) {
                _myLook = card.look;
                _myComCard = card.comCard;
                _myComBanner = card.comBanner;
              }
              _recent.remove(key);
              _recent[key] = (DateTime.now(), card);
              if (_recent.length > 32) _recent.remove(_recent.keys.first);
            }
            return card;
          },
          onError: (Object error, StackTrace stack) {
            if (_loading[key] == request && denied(error)) _recent.remove(key);
            Error.throwWithStackTrace(error, stack);
          },
        )
        .whenComplete(() {
          if (_loading[key] == request) _loading.remove(key);
        });
    _loading[key] = request;
    return request;
  }

  static bool denied(Object error) => error is ApiException && const {401, 403, 404}.contains(error.status);
}
