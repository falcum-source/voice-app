// Choosing where voice plays (phone speaker, earpiece, headphones, Bluetooth) and which microphone records, in the
// phone apps. The PC app and the website pick devices by id (VoiceController.setDevice); phones work differently:
//  * Android (android/.../AudioRoutes.kt): with game audio mode on, Android selects the media output. The app
//    can choose the microphone. With it off (call mode), the speaker, earpiece, headphones or a Bluetooth
//    device can be picked: through LiveKit's speaker preference, plus the call's own route (a call Android knows
//    about, VoiceCall.kt) or the communication device (Android 12 and newer).
//  * iPhone (ios/Runner/MicCleanup.m): the speaker or earpiece through LiveKit's speaker preference, a headset by
//    choosing its microphone (iOS sends the sound there too), and Apple's own list (AirPlay, Bluetooth). Game audio
//    mode stays as it is: it follows whether headphones are what sound plays on (audio_mode.dart), so picking the
//    speaker turns it into a normal call, as taking the headphones off does.
// Choices last until the app is closed, and are made again each time you join voice.
// LiveKit marks its audio-session controls experimental.
// ignore_for_file: experimental_member_use
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc show Helper;
import 'package:livekit_client/livekit_client.dart' show AudioManager;
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_mode.dart';

enum PhoneAudioKind { speaker, earpiece, wired, bluetooth, usb, car, airplay, builtin, other }

class PhoneAudioDevice {
  const PhoneAudioDevice({required this.id, required this.name, required this.kind, this.address, this.headphones});

  /// Unique in its list (outputs or inputs).
  final String id;
  final String name;
  final PhoneAudioKind kind;

  /// Android: the Bluetooth device's address or id. iPhone: the headset's microphone (its UID).
  final String? address;

  /// Android distinguishes Bluetooth loudspeakers from LE headsets on
  /// some routes. Fall back to the device kind when this is unknown.
  final bool? headphones;
}

/// What can be chosen right now.
class PhoneAudioChoices {
  const PhoneAudioChoices({
    this.outputs = const [],
    this.inputs = const [],
    this.now,
    this.inputNow,
    this.canChooseOutput = true,
    this.outputNote,
    this.inputNote,
    this.systemPicker = false,
  });

  final List<PhoneAudioDevice> outputs;
  final List<PhoneAudioDevice> inputs;

  /// Where sound plays now, where that's known.
  final PhoneAudioDevice? now;

  /// iPhone: the microphone recording now, where that's known.
  final PhoneAudioDevice? inputNow;
  final bool canChooseOutput;
  final String? outputNote;
  final String? inputNote;

  /// iPhone: Apple's own list of devices (AirPlay, Bluetooth) can be opened.
  final bool systemPicker;

  // Android can reuse a numeric port for a completely different device.
  // Prefer a Bluetooth route, then a unique name when a port has changed.
  PhoneAudioDevice? matchingInput(PhoneAudioDevice? selected) {
    if (selected == null) return null;
    if (!isAndroid) return inputs.where((d) => d.id == selected.id).firstOrNull;
    final same = inputs.where((d) => d.kind == selected.kind);
    if (selected.kind == PhoneAudioKind.bluetooth && selected.address != null) {
      return same.where((d) => d.address == selected.address).singleOrNull;
    }
    if (selected.kind == PhoneAudioKind.usb || selected.kind == PhoneAudioKind.bluetooth) {
      final named = same.where((d) => d.name == selected.name);
      return named.where((d) => d.id == selected.id).firstOrNull ?? named.singleOrNull;
    }
    return same.where((d) => d.id == selected.id).firstOrNull;
  }
}

class PhoneAudio extends ChangeNotifier {
  PhoneAudio._() {
    if (isAndroid) {
      _android.setMethodCallHandler((call) async {
        if (call.method == 'changed') _changed(newDevice: false);
      });
    }
    if (isIOS) onIphoneRoutes = (newDevice) => _changed(newDevice: newDevice);
  }

  static final instance = PhoneAudio._();

  /// Isolate remembered device choices without installing platform handlers.
  @visibleForTesting
  PhoneAudio.forTesting();

  static const _android = MethodChannel('destinova/audioRoutes');
  static const _iphone = MethodChannel('destinova/mic');

  /// The output chosen (null: automatic, the phone decides).
  PhoneAudioDevice? output;

  /// The microphone chosen (null: automatic).
  PhoneAudioDevice? input;

  /// Android: a microphone was chosen at some point. The voice engine can't be told to choose by itself again, so
  /// "Automatic" then picks the headset's microphone when there is one, else the phone's.
  bool _inputChosen = false;
  bool _outputMissing = false;

  /// Android: an output was picked in a call. It's kept for the next one, so "Automatic" has to be said too.
  bool _outputSent = false;

  /// iPhone: the microphone was set by choosing a headset as the output (it goes back with "Automatic").
  bool _inputFromOutput = false;

  /// Where sound plays now (for the call bar's icon); refreshed when devices change.
  PhoneAudioKind? nowKind;

  bool _inVoice = false;

  /// Asks which microphone to use with a Bluetooth headset that isn't AirPods or Beats (main.dart shows the question,
  /// see [askBluetoothMic] in ui/phone_audio_sheet.dart). Its own microphone puts the headset in call quality, so the
  /// app asks once per headset and remembers the answer, instead of quietly switching to it.
  void Function(PhoneAudioDevice headsetMic)? onBluetoothMicQuestion;
  final _bluetoothAsked = <String>{};
  static const _bluetoothAnswer = 'bluetoothMic:';

  /// AirPods and Beats keep their good sound with Apple's own handling, so they're never asked about (only their name
  /// tells them apart).
  static bool appleHeadset(String name) => RegExp('airpods|beats', caseSensitive: false).hasMatch(name);

  /// The microphone of the Bluetooth headset sound plays on now, when it can be chosen and it's one to ask about.
  @visibleForTesting
  static PhoneAudioDevice? headsetMicToAsk(PhoneAudioChoices choices) {
    final now = choices.now;
    if (now == null || now.kind != PhoneAudioKind.bluetooth || appleHeadset(now.name)) return null;
    final mics = choices.inputs.where((d) => d.kind == PhoneAudioKind.bluetooth);
    return (now.address == null ? null : mics.where((d) => d.address == now.address).firstOrNull) ??
        mics.where((d) => d.name == now.name).firstOrNull ??
        mics.singleOrNull;
  }

  /// In voice with the microphone on Automatic: a Bluetooth headset gets the answer given for it before, or the question.
  Future<void> _bluetoothMic(PhoneAudioChoices choices) async {
    final ask = onBluetoothMicQuestion;
    if (ask == null || !_inVoice || input != null) return;
    final mic = headsetMicToAsk(choices);
    if (mic == null) return;
    final answer = (await SharedPreferences.getInstance()).getString(_bluetoothAnswer + mic.name);
    if (!_inVoice || input != null) return;
    if (answer == 'headset') return setInput(mic);
    if (answer == 'phone') return _usePhoneMic(choices);
    if (_bluetoothAsked.add(mic.name)) ask(mic);
  }

  /// The answer to [onBluetoothMicQuestion], kept for that headset.
  Future<void> answerBluetoothMic(PhoneAudioDevice mic, {required bool headset}) async {
    await (await SharedPreferences.getInstance()).setString(_bluetoothAnswer + mic.name, headset ? 'headset' : 'phone');
    if (!_inVoice || input != null) return;
    if (headset) return setInput(mic);
    return _usePhoneMic(await load());
  }

  /// Automatic records with the phone's microphone in game audio mode already; in call mode (game audio mode off) the
  /// phone would take the headset's, so the phone's is chosen.
  Future<void> _usePhoneMic(PhoneAudioChoices choices) async {
    final onHeadset = isIOS ? choices.inputNow?.kind == PhoneAudioKind.bluetooth : !gameAudioAtStart;
    if (!onHeadset) return;
    final phone = choices.inputs.where((d) => d.kind == PhoneAudioKind.builtin).firstOrNull;
    if (phone != null) await setInput(phone);
  }

  int _session = 0;
  int _refresh = 0;
  Timer? _changedTimer;

  void _changed({required bool newDevice}) {
    // iPhone: headphones just connected win over a speaker or earpiece chosen before, as they do in calls.
    if (newDevice && isIOS && (output?.kind == PhoneAudioKind.speaker || output?.kind == PhoneAudioKind.earpiece)) {
      output = null;
      if (_inVoice) unawaited(_applyOutput());
    }
    _changedTimer?.cancel();
    _changedTimer = Timer(const Duration(milliseconds: 400), () async {
      await _refreshNow();
      notifyListeners();
    });
  }

  Future<void> _refreshNow() async {
    final refresh = ++_refresh;
    final selected = input;
    final playing = output;
    try {
      var choices = await load();
      if (_refresh != refresh) return;
      final current = choices.now;
      nowKind = current?.kind;
      if (isAndroid &&
          _inVoice &&
          playing != null &&
          playing == output &&
          !gameAudioAtStart &&
          playing.kind == PhoneAudioKind.bluetooth) {
        final missing = !choices.outputs.any((d) => d.id == playing.id);
        final returned = _outputMissing && !missing && current?.id != playing.id;
        _outputMissing = missing;
        if (returned) {
          await _applyOutput();
          if (_refresh != refresh || playing != output) return;
          choices = await load();
          if (_refresh != refresh || playing != output) return;
          nowKind = choices.now?.kind;
        }
      }
      if (isAndroid &&
          _inVoice &&
          _refresh == refresh &&
          selected == input &&
          playing == output &&
          (selected != null || _inputChosen)) {
        // A route change can move the input too. Use the same device list
        // for the active output and the microphone that belongs to it.
        await _applyInput(androidDevices: choices);
      }
      if (isIOS &&
          _inVoice &&
          input == selected &&
          selected?.kind == PhoneAudioKind.bluetooth &&
          !selected!.id.startsWith(_bluetoothMicId) &&
          current != null &&
          choices.inputs.isNotEmpty) {
        // Keep the preferred UID for a reconnect. While it's unplugged, a
        // different headset mustn't inherit its call profile in game mode.
        final available =
            choices.inputs.any((d) => d.id == selected.id) ||
            choices.inputs.any((d) => d.id.startsWith(_bluetoothMicId) && d.name == selected.name);
        await setIphoneBluetoothMic(available);
      }
      if (_refresh == refresh && selected == input && selected == null) await _bluetoothMic(choices);
    } catch (_) {}
  }

  /// Called once you're in voice: the choices are made again (the voice engine and the call start fresh).
  Future<void> joined() async {
    if (!isPhone) return;
    _inVoice = true;
    final session = ++_session;
    // Android makes its call, and LiveKit sets up its routing, just after joining.
    if (isAndroid) await Future<void>.delayed(const Duration(milliseconds: 800));
    if (session != _session) return;
    try {
      if (output != null || _outputSent || isIOS) await _applyOutput();
      if (session != _session) return;
      if (isIOS && input != null) await _applyInput();
    } catch (e) {
      debugPrint('Audio devices: $e');
    }
    if (session != _session) return;
    await _refreshNow();
    if (session == _session) notifyListeners();
  }

  void left() {
    _inVoice = false;
    _outputMissing = false;
    _session++;
    _refresh++;
    _changedTimer?.cancel();
    nowKind = null;
  }

  /// iPhone: the mode changed (headphones in or out): the chosen microphone is set again.
  Future<void> modeChanged() async {
    if (!isIOS || !_inVoice) return;
    if (input != null) await _applyInput();
  }

  /// What there is to choose from now.
  Future<PhoneAudioChoices> load() async {
    if (isAndroid) return _loadAndroid();
    if (isIOS) return _loadIphone();
    return const PhoneAudioChoices(canChooseOutput: false);
  }

  /// Android's media picker can move sound without adding a device.
  /// Update the call icon without reselecting a microphone on every check.
  Future<PhoneAudioDevice?> currentAndroidOutput() async {
    final session = _session;
    final refresh = _refresh;
    final current = (await load()).now;
    if (_inVoice &&
        gameAudioAtStart &&
        _session == session &&
        _refresh == refresh &&
        current != null &&
        nowKind != current.kind) {
      nowKind = current.kind;
      notifyListeners();
    }
    return current;
  }

  Future<void> setOutput(PhoneAudioDevice? device) async {
    final session = _session;
    final had = output;
    final linked = _inputFromOutput;
    output = device;
    _outputMissing = false;
    if (isIOS && _inputFromOutput) {
      // A headset chosen before set the microphone too: that goes with it.
      if (had != null && input?.address == had.address) input = null;
      _inputFromOutput = false;
    }
    if (isIOS && device != null && device.id.startsWith('port:')) {
      // A headset: its microphone is chosen, which sends the sound there too.
      input = PhoneAudioDevice(id: device.address!, name: device.name, kind: device.kind, address: device.address);
      _inputFromOutput = true;
    }
    notifyListeners();
    if (isIOS && (linked || _inputFromOutput)) {
      final bluetooth = input?.kind == PhoneAudioKind.bluetooth;
      if (_inVoice) {
        await setIphoneBluetoothMic(bluetooth);
      } else {
        iphoneBluetoothMic = bluetooth;
      }
    }
    bool current() => _inVoice && session == _session && output == device;
    if (current()) {
      await _applyOutput();
      if (!current()) return;
      // iPhone: setting the speaker up again makes iOS forget the chosen microphone. Android: a new call route can
      // move the voice engine's microphone.
      if (isIOS) await _applyInput();
      if (!current()) return;
      await _refreshNow();
      if (current()) notifyListeners();
    }
  }

  Future<void> setInput(PhoneAudioDevice? device) async {
    final session = _session;
    final before = output;
    input = device;
    _inputFromOutput = false;
    if (isAndroid && device != null) _inputChosen = true;
    bool current() => _inVoice && session == _session && input == device;
    notifyListeners();
    if (isIOS) {
      // A Bluetooth headset's microphone needs the headset on its call profile in game audio mode (audio_mode.dart).
      final bluetooth = device?.kind == PhoneAudioKind.bluetooth;
      if (_inVoice) {
        await setIphoneBluetoothMic(bluetooth);
      } else {
        iphoneBluetoothMic = bluetooth;
      }
      notifyListeners();
    }
    if (current()) {
      await _applyInput();
      if (!current() || output != before) return;
      // Android: a Bluetooth headset's microphone only works while the call's sound is on it too.
      if (isAndroid && device != null && device.kind == PhoneAudioKind.bluetooth) {
        final choices = await load();
        if (!current() || output != before) return;
        final headsets = choices.outputs.where((d) => d.kind == PhoneAudioKind.bluetooth).toList();
        final headset = device.address != null
            ? headsets.where((d) => d.address == device.address).firstOrNull
            : headsets.where((d) => d.name == device.name).singleOrNull ??
                  (output?.kind == PhoneAudioKind.bluetooth ? null : headsets.singleOrNull);
        if (headset != null && choices.canChooseOutput && headset.id != before?.id) await setOutput(headset);
      }
    }
  }

  /// iPhone: opens Apple's own list of where sound can play. False if it couldn't be opened.
  Future<bool> showSystemPicker() async {
    if (!isIOS) return false;
    try {
      return await _iphone.invokeMethod<bool>('routePicker') ?? false;
    } catch (e) {
      debugPrint('Route picker: $e');
      return false;
    }
  }

  // ---- Making the choices ----

  Future<void> _speaker({required bool preferred, bool force = false}) async {
    final manager = AudioManager.instance;
    if (manager.isSpeakerOutputPreferred == preferred && manager.isSpeakerOutputForced == (preferred && force)) return;
    await manager.setSpeakerOutputPreferred(preferred, force: force);
    // The appleVoice fix and a headset's microphone (Apple's call processing): Apple's ducking setting goes with the
    // audio session's setup, made again just now.
    if (isIOS && iphoneGameAudio.value && (iphoneFix('appleVoice') || iphoneBluetoothMic)) {
      unawaited(appleDuckingAgain());
    }
  }

  Future<void> _applyOutput() async {
    final session = _session;
    final selected = output;
    final kind = selected?.kind;
    try {
      if (isAndroid) {
        // Game audio mode: Android chooses (see the top of this file).
        if (gameAudioAtStart) return;
        final before = (AudioManager.instance.isSpeakerOutputPreferred, AudioManager.instance.isSpeakerOutputForced);
        await _speaker(preferred: kind != PhoneAudioKind.earpiece, force: kind == PhoneAudioKind.speaker);
        // LiveKit's routing runs on its own thread: the exact device is set after it.
        final after = (AudioManager.instance.isSpeakerOutputPreferred, AudioManager.instance.isSpeakerOutputForced);
        if (before != after) await Future<void>.delayed(const Duration(milliseconds: 300));
        if (!_inVoice || _session != session || output != selected) return;
        _outputSent = selected != null;
        await _android.invokeMethod<bool>('setOutput', {
          'kind': switch (kind) {
            null => 'auto',
            PhoneAudioKind.speaker => 'speaker',
            PhoneAudioKind.earpiece => 'earpiece',
            PhoneAudioKind.bluetooth => 'bluetooth',
            _ => 'wired',
          },
          'address': selected?.address,
        });
      } else if (isIOS) {
        await _speaker(preferred: kind != PhoneAudioKind.earpiece, force: kind == PhoneAudioKind.speaker);
      }
    } catch (e) {
      debugPrint('Choosing where sound plays: $e');
    }
  }

  static PhoneAudioDevice? _androidAutomatic(PhoneAudioChoices devices) {
    final now = devices.now;
    Iterable<PhoneAudioDevice> of(PhoneAudioKind kind) => devices.inputs.where((d) => d.kind == kind);
    if (now != null && now.kind == PhoneAudioKind.bluetooth) {
      final headsets = of(PhoneAudioKind.bluetooth);
      final paired = now.address == null
          ? headsets.where((d) => d.name == now.name).singleOrNull
          : headsets.where((d) => d.address == now.address).singleOrNull;
      if (paired != null) return paired;
      final only = headsets.singleOrNull;
      if (only != null && (now.address == null || only.address == null)) return only;
    }
    return of(PhoneAudioKind.wired).firstOrNull ??
        of(PhoneAudioKind.usb).firstOrNull ??
        of(PhoneAudioKind.builtin).firstOrNull;
  }

  Future<void> _applyInput({PhoneAudioChoices? androidDevices}) async {
    final session = _session;
    final selected = input;
    bool current() => _inVoice && session == _session && input == selected;
    if (!current()) return;
    try {
      if (isAndroid) {
        if (androidDevices == null && selected != null) {
          await rtc.Helper.selectAudioInput(selected.id);
          return;
        }
        final choices = androidDevices ?? await load();
        if (!current()) return;
        final match = choices.matchingInput(selected);
        // Keep the preference while unplugged. A different USB or Bluetooth
        // device must not inherit the selection through a recycled port.
        final device = selected == null
            ? _androidAutomatic(choices)
            : match ?? choices.inputs.where((d) => d.kind == PhoneAudioKind.builtin).firstOrNull;
        if (device == null) return;
        await rtc.Helper.selectAudioInput(device.id);
        if (current() &&
            selected != null &&
            match != null &&
            (match.id != selected.id || match.address != selected.address)) {
          input = match;
        }
      } else if (isIOS) {
        var chosen = input;
        if (chosen != null && chosen.id.startsWith(_bluetoothMicId)) {
          // The headset's microphone appears once it's on its call profile: wait for iOS to list it.
          final name = chosen.name;
          PhoneAudioDevice? found;
          // HFP may already be available. Retry only while the profile is switching.
          for (var i = 0; i <= 10 && found == null; i++) {
            if (i > 0) await Future<void>.delayed(const Duration(milliseconds: 300));
            if (!current()) return;
            final listed = (await load()).inputs
                .where((d) => d.kind == PhoneAudioKind.bluetooth && !d.id.startsWith(_bluetoothMicId))
                .toList();
            if (!current()) return;
            // An unrelated call profile may already be available. Wait
            // for the selected headset instead of routing to the first one.
            found = listed.where((d) => d.name == name).singleOrNull;
          }
          if (found == null) {
            // This device may only support playback. Return to automatic
            // input and music playback instead of staying in call mode.
            await setInput(null);
            return;
          }
          // Still the one chosen: it's that microphone now.
          input = found;
          chosen = found;
          notifyListeners();
          if (!_inVoice || session != _session || input != found) return;
        }
        await _iphone.invokeMethod<bool>('setInput', chosen?.address);
      }
    } catch (e) {
      debugPrint('Choosing the microphone: $e');
    }
  }

  // ---- What there is ----

  static List<Map<Object?, Object?>> _maps(Object? list) =>
      list is List ? list.whereType<Map<Object?, Object?>>().toList() : const [];

  static PhoneAudioKind _androidKind(Object? kind) => switch (kind) {
    'speaker' => PhoneAudioKind.speaker,
    'earpiece' => PhoneAudioKind.earpiece,
    'wired' => PhoneAudioKind.wired,
    'usb' => PhoneAudioKind.usb,
    'bluetooth' => PhoneAudioKind.bluetooth,
    'builtin' => PhoneAudioKind.builtin,
    _ => PhoneAudioKind.other,
  };

  static PhoneAudioDevice _androidOutput(Map<Object?, Object?> m) {
    final kind = _androidKind(m['kind']);
    final address = m['address'] as String?;
    return PhoneAudioDevice(
      id: address == null ? kind.name : '${kind.name}:$address',
      name: (m['name'] as String?) ?? kind.name,
      kind: kind,
      address: address,
      headphones: m['headphones'] as bool?,
    );
  }

  Future<PhoneAudioChoices> _loadAndroid() async {
    final map = await _android.invokeMapMethod<String, Object?>('state') ?? const {};
    final outputs = [for (final m in _maps(map['outputs'])) _androidOutput(m)];
    final now = map['now'] is Map ? _androidOutput(map['now']! as Map<Object?, Object?>) : null;
    final media = map['media'] is Map ? _androidOutput(map['media']! as Map<Object?, Object?>) : null;
    var inputs = [
      for (final m in _maps(map['inputs']))
        PhoneAudioDevice(
          id: (m['id'] as String?) ?? '',
          name: (m['name'] as String?) ?? 'Microphone',
          kind: _androidKind(m['kind']),
          address: m['address'] as String?,
        ),
    ].where((d) => d.id.isNotEmpty).toList();
    if (gameAudioAtStart) {
      final bluetooth = inputs.any((d) => d.kind == PhoneAudioKind.bluetooth);
      inputs = inputs.where((d) => d.kind != PhoneAudioKind.bluetooth).toList();
      return PhoneAudioChoices(
        inputs: inputs,
        now: media,
        canChooseOutput: false,
        outputNote:
            'Game audio mode follows Android’s media output. To pick the speaker or earpiece yourself, '
            'turn off game audio mode.',
        inputNote: bluetooth ? 'A Bluetooth headset’s microphone works with game audio mode off.' : null,
      );
    }
    return PhoneAudioChoices(outputs: outputs, inputs: inputs, now: now);
  }

  /// iPhone: a Bluetooth headset playing music-quality sound (A2DP) lists no microphone; this stands for it until
  /// it's chosen and the headset switches to its call profile.
  static const _bluetoothMicId = 'bt-mic:';

  static const _headsetPorts = {'HeadsetMicrophone', 'MicrophoneWired', 'BluetoothHFP', 'USBAudio', 'CarAudio'};

  static PhoneAudioKind _iphoneKind(String type) => switch (type) {
    'Speaker' => PhoneAudioKind.speaker,
    'Receiver' => PhoneAudioKind.earpiece,
    'MicrophoneBuiltIn' => PhoneAudioKind.builtin,
    'Headphones' || 'MicrophoneWired' || 'HeadsetMicrophone' => PhoneAudioKind.wired,
    'BluetoothA2DPOutput' || 'BluetoothHFP' || 'BluetoothLE' => PhoneAudioKind.bluetooth,
    'USBAudio' => PhoneAudioKind.usb,
    'CarAudio' => PhoneAudioKind.car,
    'AirPlay' => PhoneAudioKind.airplay,
    // Any newer Bluetooth port.
    _ when type.contains('Bluetooth') => PhoneAudioKind.bluetooth,
    _ => PhoneAudioKind.other,
  };

  Future<PhoneAudioChoices> _loadIphone() async {
    final map = await _iphone.invokeMapMethod<String, Object?>('routes') ?? const {};
    final headset = map['headset'] == true;
    PhoneAudioDevice port(Map<Object?, Object?> m, String prefix) {
      final type = (m['type'] as String?) ?? '';
      final uid = (m['uid'] as String?) ?? '';
      final kind = _iphoneKind(type);
      final name = switch (kind) {
        PhoneAudioKind.speaker => 'Phone speaker',
        PhoneAudioKind.earpiece => 'Phone earpiece',
        PhoneAudioKind.builtin => 'Phone microphone',
        _ when type == 'HeadsetMicrophone' || type == 'MicrophoneWired' =>
          prefix == 'port:' ? 'Headphones' : 'Headset microphone',
        _ => (m['name'] as String?) ?? 'Headset',
      };
      return PhoneAudioDevice(id: '$prefix$uid', name: name, kind: kind, address: uid);
    }

    final playing = [for (final m in _maps(map['outputs'])) port(m, 'now:')];
    final available = _maps(map['inputs']);
    final outputs = <PhoneAudioDevice>[
      const PhoneAudioDevice(id: 'speaker', name: 'Phone speaker', kind: PhoneAudioKind.speaker),
      // With headphones in, iOS keeps the sound on them: the earpiece is then chosen in Apple's list ("iPhone").
      if (!headset) const PhoneAudioDevice(id: 'earpiece', name: 'Phone earpiece', kind: PhoneAudioKind.earpiece),
      for (final m in available)
        if (_headsetPorts.contains(m['type'])) port(m, 'port:'),
    ];
    final playingOn = playing.firstOrNull;
    PhoneAudioDevice? now = playingOn;
    if (playingOn != null) {
      // The same device as one listed (a Bluetooth headset is a different port for music and for calls): that one.
      final builtIn = playingOn.kind == PhoneAudioKind.speaker || playingOn.kind == PhoneAudioKind.earpiece;
      final sameKind = outputs.where((d) => d.kind == playingOn.kind);
      final same =
          sameKind.where((d) => d.address == playingOn.address).singleOrNull ??
          sameKind.where((d) => builtIn || d.name == playingOn.name).singleOrNull;
      if (same != null) {
        now = same;
      } else if (!builtIn) {
        outputs.add(playingOn);
      }
    }
    final inputs = [for (final m in available) port(m, '')];
    final recording = map['input'] as String?;
    final inputNow = recording == null ? null : inputs.where((d) => d.address == recording).firstOrNull;
    // Sound on a Bluetooth headset without its microphone listed (game audio mode uses its music profile): offer it.
    final music = playing.where((d) => d.kind == PhoneAudioKind.bluetooth).firstOrNull;
    String? inputNote;
    if (music != null && !inputs.any((d) => d.kind == PhoneAudioKind.bluetooth && d.name == music.name)) {
      inputs.add(
        PhoneAudioDevice(id: '$_bluetoothMicId${music.name}', name: music.name, kind: PhoneAudioKind.bluetooth),
      );
      inputNote =
          'Using your AirPods or headset’s microphone makes voice a call, as in other voice apps: iOS may turn '
          'your game down a little.';
    }
    return PhoneAudioChoices(
      outputs: outputs,
      inputs: inputs,
      inputNote: inputNote,
      now: now,
      inputNow: inputNow,
      systemPicker: true,
      outputNote: iphoneGameAudio.value
          ? 'Game audio mode is on while sound plays on headphones. Choosing the speaker makes voice a normal call.'
          : null,
    );
  }
}
