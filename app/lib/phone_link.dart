// "Connect your phone to your PC": the phone's screen, its sound, or both, shown and played in the Windows app,
// straight from the phone over the same Wi-Fi or a USB cable (never through our server).
//
//  * Finding each other: both devices, while their page is open, tell our server every two seconds that they're there
//    (POST /api/phone-link); it lists your other devices and passes the phone's offer to the PC you picked: its
//    Wi-Fi addresses, its port and a one-time key.
//  * The iPhone: the app writes down the offer for its screen extension and opens iOS's Start Broadcast sheet; the
//    extension (PhoneLink in ios/Broadcast/SampleHandler.swift) then waits for the PC and sends it the screen (H.264 or JPEG
//    pictures) and the sound (plain samples). Over a cable the PC reaches it through Apple's device service, which
//    the Apple Devices app (or iTunes) puts on the PC.
//  * The PC (phone_link_io.dart): tries the cable first, then each Wi-Fi address, and shows what comes in.
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'audio_mode.dart' show isIOS;
import 'desktop.dart';
import 'image_resources.dart';
import 'phone_link_stub.dart' if (dart.library.io) 'phone_link_io.dart';

export 'phone_link_stub.dart' if (dart.library.io) 'phone_link_io.dart' show linkSoundOutputs;

enum PhoneLinkMode {
  both('Screen and audio', screen: true, sound: true),
  audioOnly('Audio only', screen: false, sound: true),
  screenOnly('Screen only', screen: true, sound: false);

  const PhoneLinkMode(this.label, {required this.screen, required this.sound});
  final String label;
  final bool screen;
  final bool sound;

  Map<String, bool> get flags => {'screen': screen, 'sound': sound};
}

/// One of your other devices with its page open: [kind] 'pc' or 'phone'.
class LinkDevice {
  const LinkDevice(this.device, this.kind, this.name);
  final String device;
  final String kind;
  final String name;
}

class PhoneLink extends ChangeNotifier {
  PhoneLink._();
  static final instance = PhoneLink._();

  /// ReplayKit sends the screen and app audio on iPhone and iPad.
  static bool get canSend => isIOS;

  /// The PC that shows it: the Windows app.
  static bool get canShow => Desktop.available;

  static const port = 47823;
  static const _stream = MethodChannel('destinova/stream');

  Api? _api;
  Timer? _beat;
  bool _beating = false;
  bool _sendAfterBeat = false;
  bool discoveryFailed = false;
  int _pages = 0;

  /// Your other devices that are ready (PCs on the phone, phones on the PC).
  List<LinkDevice> devices = const [];

  /// Phone: 'off', 'starting' (Start Broadcast sheet), 'waiting' (for the PC), 'connected'.
  /// PC: 'off', 'connecting', 'connected'.
  String state = 'off';

  /// 'cable' or 'wifi' while connected.
  String? route;

  /// Why the last connection ended or didn't start.
  String? error;

  /// Phone: the PC it goes to. PC: the phone it comes from.
  LinkDevice? other;

  /// What goes over: chosen on the phone.
  PhoneLinkMode mode = PhoneLinkMode.both;

  /// PC: the newest picture from the phone (null with sound only, or before the first).
  final frame = ValueNotifier<ui.Image?>(null);

  /// PC: where the phone's sound plays (an index of [linkSoundOutputs]; null: Windows' default).
  int? soundOutput;

  // ---- Both: the page is open (or a connection is on) ----

  /// The page opened: starts telling the server this device is here.
  void open(Api api) {
    _api = api;
    _pages++;
    if (canSend && _phoneModel == null) unawaited(_identifyPhone());
    _startBeat();
  }

  /// The page closed: stops, unless connected (the connection goes on, and so does the telling).
  void close() {
    _pages = max(0, _pages - 1);
    if (_pages == 0 && state == 'off') _stopBeat();
  }

  void _startBeat() {
    if (_beat != null) return;
    unawaited(_tick());
    _beat = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(_tick()));
  }

  void _stopBeat() {
    _beat?.cancel();
    _beat = null;
    devices = const [];
    discoveryFailed = false;
    unawaited(_api?.phoneLinkLeft().catchError((Object _) {}));
  }

  final _outbox = <Map<String, Object?>>[];

  // Connect can be tapped during a presence check. Send the offer as soon as
  // that check ends, before iOS suspends the app behind the broadcast.
  void _sendNow() {
    if (_beating) {
      _sendAfterBeat = true;
    } else {
      unawaited(_tick());
    }
  }

  Future<void> _tick() async {
    final api = _api;
    if (api == null || _beating) return;
    _beating = true;
    try {
      // The phone keeps offering until the PC is connected (the PC may open its page after).
      final offer = _offer;
      final send = [..._outbox, if (offer != null && (state == 'waiting' || state == 'starting')) offer];
      _outbox.clear();
      final answer = await api.phoneLink(canShow ? 'pc' : 'phone', localName, send: send);
      if (_pages == 0 && state == 'off') return;
      discoveryFailed = false;
      devices = [
        for (final d in (answer['devices'] as List? ?? const []).cast<Map<String, dynamic>>())
          if (d['kind'] != (canShow ? 'pc' : 'phone'))
            LinkDevice(d['device'] as String, d['kind'] as String, d['name'] as String? ?? ''),
      ];
      for (final m in (answer['inbox'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        _received(m['from'] as String, (m['message'] as Map).cast<String, dynamic>());
      }
      notifyListeners();
    } catch (_) {
      if (_pages > 0 && !discoveryFailed) {
        discoveryFailed = true;
        devices = const [];
        notifyListeners();
      }
    } finally {
      _beating = false;
      if (_sendAfterBeat) {
        _sendAfterBeat = false;
        if (_beat != null) unawaited(_tick());
      }
    }
  }

  String? _phoneModel;

  Future<void> _identifyPhone() async {
    try {
      final info = await DeviceInfoPlugin().iosInfo;
      // Only advertise the model, never the owner's personal device name.
      _phoneModel = info.modelName.startsWith('iP') ? info.modelName : info.model;
    } catch (_) {
      // Discovery still works without model information.
    }
  }

  String get localName {
    if (canShow) {
      final host = linkHostName();
      return host.isEmpty ? 'PC' : host;
    }
    return isIOS ? (_phoneModel ?? 'iPhone or iPad') : 'Phone';
  }

  void _received(String from, Map<String, dynamic> message) {
    if (!canShow) {
      // The PC's Disconnect: the broadcast stops too.
      if (message['type'] == 'bye' && other?.device == from && state != 'off') unawaited(disconnect());
      return;
    }
    switch (message['type']) {
      case 'offer':
        final key = message['key'];
        if (key is! String || key == _key) return;
        final name = devices.where((d) => d.device == from).firstOrNull?.name ?? 'Your phone';
        _connect(LinkDevice(from, 'phone', name), key,
            [for (final ip in (message['ips'] as List? ?? const [])) if (ip is String) ip], avc: message['avc'] == true);
      case 'bye':
        if (other?.device == from) _disconnectPc(null);
    }
  }

  // ---- The phone ----

  Map<String, Object?>? _offer;
  Timer? _watch;
  DateTime? _startedAt;

  /// Sends this phone's screen and/or sound to [pc].
  Future<void> connect(LinkDevice pc) async {
    if (!canSend || state != 'off') return;
    final random = Random.secure();
    final key = [for (var i = 0; i < 32; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    final ips = await linkAddresses();
    if (state != 'off' || _pages == 0) return;
    final config = {'key': key, ...mode.flags};
    other = pc;
    error = null;
    route = null;
    state = 'starting';
    _offer = {
      'to': pc.device,
      'message': {'type': 'offer', 'ips': ips, 'port': port, 'avc': mode.screen, ...config},
    };
    notifyListeners();
    _sendNow();
    try {
      final answer = await _stream.invokeMethod<String>('linkStart', config);
      if (answer != 'armed') {
        _ended(answer?.replaceFirst('error: ', '') ?? 'It didn’t start.');
        return;
      }
    } catch (e) {
      _ended('It didn’t start: $e');
      return;
    }
    _startedAt = DateTime.now();
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_checkPhone()));
  }

  Future<void> _checkPhone() async {
    Map<String, Object?>? status;
    try {
      status = (await _stream.invokeMethod<Map<Object?, Object?>>('linkStatus'))?.map((k, v) => MapEntry('$k', v));
    } catch (_) {
      return;
    }
    if (status == null) {
      // Start Broadcast not tapped (yet): the extension takes a start up to two minutes later.
      if (state == 'starting' && DateTime.now().difference(_startedAt!) > const Duration(minutes: 2)) _ended(null);
      return;
    }
    final next = status['state'] as String? ?? 'off';
    final at = (status['at'] as num?)?.toDouble() ?? 0;
    if (next == 'off') return _ended(status['error'] as String?);
    // The extension writes every two seconds: silence means iOS closed it.
    if (DateTime.now().millisecondsSinceEpoch / 1000 - at > 10) return _ended('The connection stopped.');
    final nextRoute = status['route'] as String?;
    if (next != state || nextRoute != route) {
      state = next;
      route = nextRoute;
      notifyListeners();
    }
  }

  /// Stops sending (the phone's Disconnect).
  Future<void> disconnect() async {
    if (canShow) return _disconnectPc(null, tell: true);
    try {
      await _stream.invokeMethod('linkStop');
    } catch (_) {}
    if (other case final pc?) _outbox.add({'to': pc.device, 'message': {'type': 'bye'}});
    unawaited(_tick());
    _ended(null);
  }

  void _ended(String? why) {
    _watch?.cancel();
    _watch = null;
    _offer = null;
    error = why;
    state = 'off';
    route = null;
    notifyListeners();
    if (_pages == 0) _stopBeat();
  }

  // ---- The PC ----

  static const _video = MethodChannel('destinova/desktop');
  int? texture;
  bool _buffering = false;
  double playbackVolume = 1;

  Future<String> mirrorControls(String action) async {
    if (action == 'open' || action == 'close') _buffering = action == 'open';
    return await _video.invokeMethod<String>('mirrorControls', {'action': action}) ?? '0';
  }

  int videoWidth = 0, videoHeight = 0, decodedFps = 0;
  bool _avc = false;
  int _jpegFrames = 0, _submitted = 0;
  Timer? _stats;
  bool _software = false;

  Future<int?> _openDecoder(bool software) async {
    try {
      final id = await _video.invokeMethod<int>('phoneVideoOpen', {'hardware': !software});
      return id != null && id >= 0 ? id : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  void _stopVideo() {
    _stats?.cancel();
    _stats = null;
    if (texture != null) unawaited(_video.invokeMethod<void>('phoneVideoClose'));
    texture = null;
    videoWidth = videoHeight = decodedFps = _submitted = _jpegFrames = 0;
    final old = frame.value;
    frame.value = null;
    old?.dispose();
  }

  void _retryVideo(int attempt) {
    final phone = other;
    final key = _key;
    if (attempt != _attempt || phone == null || key == null || texture == null) return;
    // A failed hardware decoder gets one software attempt, then the original JPEG protocol.
    _connect(phone, key, _ips, avc: !_software, software: true);
  }

  void _measure(int attempt) {
    final clock = Stopwatch()..start();
    var previous = 0, lastInput = 0, stalled = 0;
    var reading = false;
    _stats = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (reading || !phoneScreen) return;
      reading = true;
      final id = texture;
      try {
        var count = _jpegFrames;
        if (id != null) {
          final packed = await _video.invokeMethod<int>('phoneVideoStats') ?? 0;
          if (attempt != _attempt || id != texture) return;
          videoWidth = (packed >> 16) & 0xffff;
          videoHeight = packed & 0xffff;
          count = packed >> 32;
          stalled = count == previous && _submitted > lastInput ? stalled + 1 : 0;
          lastInput = _submitted;
          if (stalled >= 3) return _retryVideo(attempt);
        } else {
          videoWidth = frame.value?.width ?? 0;
          videoHeight = frame.value?.height ?? 0;
        }
        decodedFps = ((count - previous) * 1000000 / max(1, clock.elapsedMicroseconds)).round();
        previous = count;
        clock.reset();
        notifyListeners();
      } on PlatformException {
        _retryVideo(attempt);
      } finally {
        reading = false;
      }
    });
  }

  Future<void> _submit(Uint8List bytes, int attempt) async {
    if (texture == null) return;
    _submitted++;
    try {
      if (await _video.invokeMethod<bool>('phoneVideoFrame', bytes) != true) _retryVideo(attempt);
    } on PlatformException {
      _retryVideo(attempt);
    }
  }

  String? _key;
  List<String> _ips = const [];
  LinkConnection? _link;
  LinkSound? _player;
  int _attempt = 0;
  bool _decoding = false;
  Uint8List? _nextPicture;

  /// What the phone said it sends (its first message).
  bool phoneScreen = true;
  bool phoneSound = true;

  void _connect(LinkDevice phone, String keyHex, List<String> ips, {required bool avc, bool software = false}) {
    _closeLink();
    _avc = avc;
    _software = software;
    _key = keyHex;
    _ips = ips;
    other = phone;
    error = null;
    state = 'connecting';
    notifyListeners();
    final key = Uint8List.fromList([
      for (var i = 0; i + 1 < keyHex.length; i += 2) int.parse(keyHex.substring(i, i + 2), radix: 16),
    ]);
    final attempt = ++_attempt;
    unawaited(() async {
      if (avc) {
        final id = await _openDecoder(software);
        if (attempt != _attempt) {
          if (id != null && state == 'off') unawaited(_video.invokeMethod<void>('phoneVideoClose'));
          return;
        }
        texture = id;
      }
      // The phone may still be on its Start Broadcast sheet: keep trying for two minutes.
      final until = DateTime.now().add(const Duration(minutes: 2));
      while (attempt == _attempt && DateTime.now().isBefore(until)) {
        final link = await openLink(ips, port, key, video: texture != null);
        if (attempt != _attempt) {
          link?.close();
          return;
        }
        if (link != null) return _connected(link, attempt);
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (attempt == _attempt) {
        _disconnectPc('Couldn’t reach your phone. On Wi-Fi, check both are on the same network. By cable, check the '
            'Apple Devices app is on this PC and the phone trusts it.');
      }
    }());
  }

  void _connected(LinkConnection link, int attempt) {
    _link = link;
    route = link.route;
    state = 'connected';
    notifyListeners();
    _measure(attempt);
    _player ??= LinkSound(soundOutput);
    var lastHeard = DateTime.now();
    final alive = Timer.periodic(const Duration(seconds: 2), (t) {
      if (attempt != _attempt) return t.cancel();
      // The phone sends something every two seconds at least.
      if (DateTime.now().difference(lastHeard) > const Duration(seconds: 8)) link.close();
    });
    link.messages.listen(
      (m) {
        if (attempt != _attempt) return;
        lastHeard = DateTime.now();
        final (type, body) = m;
        switch (type) {
          case 5:
            unawaited(_submit(body, attempt));
          case 1:
            if (texture != null) {
              _stopVideo();
              _measure(attempt);
              notifyListeners();
            }
            _picture(body);
          case 2:
            if (body.length > 5) {
              final view = ByteData.sublistView(body);
              final rate = view.getUint32(0);
              final channels = view.getUint8(4);
              final samples = Uint8List.sublistView(body, 5);
              if (_buffering) {
                unawaited(_video.invokeMethod<void>('mirrorAudio', {'rate': rate, 'channels': channels, 'bytes': samples}));
              }
              _player?.play(rate, channels, samples, volume: playbackVolume);
            }
          case 3:
            final text = String.fromCharCodes(body);
            phoneScreen = !text.contains('"screen":false');
            phoneSound = !text.contains('"sound":false');
            notifyListeners();
        }
      },
      onDone: () {
        alive.cancel();
        if (attempt != _attempt) return;
        // Lost (the phone locked, the cable came out, the Wi-Fi dropped): try again while the offer is fresh.
        _link = null;
        final phone = other;
        final key = _key;
        if (phone != null && key != null) {
          _key = null;
          _connect(phone, key, _ips, avc: _avc, software: _software);
        }
      },
    );
  }

  // One picture decoded at a time; the newest waits, older ones are skipped.
  void _picture(Uint8List jpeg) {
    if (_decoding) {
      _nextPicture = jpeg;
      return;
    }
    _decoding = true;
    unawaited(() async {
      var bytes = jpeg;
      while (true) {
        final attempt = _attempt;
        try {
          final picture = await takeFirstFrame(await ui.instantiateImageCodec(bytes));
          if (attempt != _attempt || state != 'connected') {
            picture.dispose();
          } else {
            final old = frame.value;
            if (_buffering) {
              unawaited(_video.invokeMethod<void>('mirrorJpeg', {
                'bytes': bytes, 'width': picture.width, 'height': picture.height,
              }));
            }
            _jpegFrames++;
            frame.value = picture;
            old?.dispose();
          }
        } catch (_) {}
        final next = _nextPicture;
        _nextPicture = null;
        if (next == null || state != 'connected') break;
        bytes = next;
      }
      _decoding = false;
    }());
  }

  /// PC: plays the phone's sound on [output] from now on.
  void setSoundOutput(int? output) {
    soundOutput = output;
    _player?.dispose();
    _player = state == 'connected' ? LinkSound(output) : null;
    notifyListeners();
  }

  void _closeLink() {
    if (_buffering) unawaited(mirrorControls('close'));
    playbackVolume = 1;
    _attempt++;
    _stopVideo();
    _link?.close();
    _link = null;
    _player?.dispose();
    _player = null;
    _nextPicture = null;
  }

  void _disconnectPc(String? why, {bool tell = false}) {
    final phone = other;
    if (tell && phone != null) _outbox.add({'to': phone.device, 'message': {'type': 'bye'}});
    _closeLink();
    _key = null;
    state = 'off';
    route = null;
    error = why;
    notifyListeners();
    if (_pages == 0) _stopBeat();
  }
}
