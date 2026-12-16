// Choosing where voice plays (phone speaker, earpiece, headphones, Bluetooth) and which microphone records, in the
// phone apps. The PC app and the website pick devices by id (VoiceController.setDevice); phones work differently:
//  * Android (android/.../AudioRoutes.kt): with game audio mode on, voice plays as media, which Android sends to
//    headphones or Bluetooth when they're connected and to the speaker otherwise, and apps can't change that, so only
//    the microphone can be chosen then. With it off (call mode), the speaker, earpiece, headphones or a Bluetooth
//    device can be picked: through LiveKit's speaker preference, plus the call's own route (a call Android knows
//    about, VoiceCall.kt) or the communication device (Android 12 and newer).
//  * iPhone (ios/Runner/MicCleanup.m): the speaker or earpiece through LiveKit's speaker preference, a headset by
//    choosing its microphone (iOS sends the sound there too), and Apple's own list (AirPlay, Bluetooth). Game audio
//    mode stays as it is: it follows whether headphones are what sound plays on (audio_mode.dart), so picking the
//    speaker turns it into a normal call, as taking the headphones off does.
//    "Automatic" uses the headset's microphone when there is one, a Bluetooth headset's too; that puts the headset on
//    its call profile (call-quality sound), so the call shows a tip to switch to the phone's microphone for full sound.
// Choices last until the app is closed, and are made again each time you join voice.
// LiveKit marks its audio-session controls experimental.
// ignore_for_file: experimental_member_use
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc show Helper;
import 'package:livekit_client/livekit_client.dart' show AudioManager;

import 'audio_mode.dart';

enum PhoneAudioKind { speaker, earpiece, wired, bluetooth, usb, car, airplay, builtin, other }

class PhoneAudioDevice {
  const PhoneAudioDevice({required this.id, required this.name, required this.kind, this.address});

  /// Unique in its list (outputs or inputs).
  final String id;
  final String name;
  final PhoneAudioKind kind;

  /// Android: the Bluetooth device's address or id. iPhone: the headset's microphone (its UID).
  final String? address;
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

  static const _android = MethodChannel('destinova/audioRoutes');
  static const _iphone = MethodChannel('destinova/mic');

  /// The output chosen (null: automatic, the phone decides).
  PhoneAudioDevice? output;

  /// The microphone chosen (null: automatic).
  PhoneAudioDevice? input;

  /// Android: a microphone was chosen at some point. The voice engine can't be told to choose by itself again, so
  /// "Automatic" then picks the headset's microphone when there is one, else the phone's.
  bool _inputChosen = false;

  /// iPhone: the microphone was set by choosing a headset as the output (it goes back with "Automatic").
  bool _inputFromOutput = false;

  /// Where sound plays now (for the call bar's icon); refreshed when devices change.
  PhoneAudioKind? nowKind;

  bool _inVoice = false;
  Timer? _changedTimer;

  void _changed({required bool newDevice}) {
    // iPhone: headphones just connected win over a speaker or earpiece chosen before, as they do in calls.
    if (newDevice && isIOS && (output?.kind == PhoneAudioKind.speaker || output?.kind == PhoneAudioKind.earpiece)) {
      output = null;
      if (_inVoice) unawaited(_applyOutput());
    }
    _changedTimer?.cancel();
    _changedTimer = Timer(const Duration(milliseconds: 400), () async {
      // Android: the voice engine's microphone is set again (a device coming or going, or the call's route changing,
      // can move it), the chosen one or, after a choice, "Automatic"'s pick.
      if (isAndroid && _inVoice && (input != null || _inputChosen)) await _applyInput();
      await _refreshNow();
      // iPhone, "Automatic": a Bluetooth headset connected or gone, its microphone is used or not.
      if (isIOS && _inVoice && input == null && iphoneMicAutomatic) {
        final bluetooth = await iphoneSoundOnBluetooth();
        if (_inVoice && input == null && iphoneMicAutomatic && bluetooth != iphoneBluetoothMic) {
          await setIphoneBluetoothMic(bluetooth);
          await _applyInput();
          await _refreshNow();
        }
      }
      notifyListeners();
    });
  }

  Future<void> _refreshNow() async {
    try {
      nowKind = (await load()).now?.kind;
    } catch (_) {}
  }

  /// Called once you're in voice: the choices are made again (the voice engine and the call start fresh).
  Future<void> joined() async {
    if (!isPhone) return;
    _inVoice = true;
    // Android makes its call, and LiveKit sets up its routing, just after joining.
    if (isAndroid) await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!_inVoice) return;
    try {
      if (output != null || isIOS) await _applyOutput();
      if (input != null || _inputChosen || (isIOS && iphoneBluetoothMic)) await _applyInput();
    } catch (e) {
      debugPrint('Audio devices: $e');
    }
    await _refreshNow();
    notifyListeners();
  }

  void left() {
    _inVoice = false;
  }

  /// iPhone: the mode changed (headphones in or out): the chosen microphone is set again.
  Future<void> modeChanged() async {
    if (!isIOS || !_inVoice) return;
    if (input != null || iphoneBluetoothMic) await _applyInput();
  }

  /// What there is to choose from now.
  Future<PhoneAudioChoices> load() async {
    if (isAndroid) return _loadAndroid();
    if (isIOS) return _loadIphone();
    return const PhoneAudioChoices(canChooseOutput: false);
  }

  Future<void> setOutput(PhoneAudioDevice? device) async {
    final had = output;
    output = device;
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
    if (_inVoice) {
      await _applyOutput();
      // iPhone: setting the speaker up again makes iOS forget the chosen microphone. Android: a new call route can
      // move the voice engine's microphone.
      if (isIOS || input != null || _inputChosen) await _applyInput();
      await _refreshNow();
      notifyListeners();
    }
  }

  Future<void> setInput(PhoneAudioDevice? device) async {
    input = device;
    _inputFromOutput = false;
    if (device != null) _inputChosen = true;
    notifyListeners();
    if (isIOS) {
      // A Bluetooth headset's microphone needs the headset on its call profile in game audio mode (audio_mode.dart).
      // "Automatic" uses it whenever sound plays on a Bluetooth headset.
      iphoneMicAutomatic = device == null;
      final bluetooth = device == null
          ? await iphoneSoundOnBluetooth()
          : device.kind == PhoneAudioKind.bluetooth;
      if (_inVoice) {
        await setIphoneBluetoothMic(bluetooth);
      } else {
        iphoneBluetoothMic = bluetooth;
      }
      notifyListeners();
    }
    if (_inVoice) {
      await _applyInput();
      // Android: a Bluetooth headset's microphone only works while the call's sound is on it too.
      if (isAndroid && device?.kind == PhoneAudioKind.bluetooth && output?.kind != PhoneAudioKind.bluetooth) {
        final choices = await load();
        final headset = choices.outputs.where((d) => d.kind == PhoneAudioKind.bluetooth).firstOrNull;
        if (headset != null && choices.canChooseOutput) await setOutput(headset);
      }
    }
  }

  /// iPhone: "Automatic" is using a Bluetooth headset's microphone in game audio mode, so the headset plays
  /// call-quality sound ([bluetoothMicTip]).
  bool get bluetoothMicByAutomatic =>
      isIOS && input == null && iphoneMicAutomatic && iphoneBluetoothMic && iphoneGameAudio.value;

  static const bluetoothMicTip =
      'Your Bluetooth headset’s microphone is used, which puts the headset in call quality. For full sound, choose '
      'Phone microphone.';

  /// The tip under [bluetoothMicByAutomatic] was closed (until the app is opened again).
  bool bluetoothTipClosed = false;

  void closeBluetoothTip() {
    bluetoothTipClosed = true;
    notifyListeners();
  }

  /// Uses the phone's own microphone (full sound on a Bluetooth headset). False if there's none listed.
  Future<bool> usePhoneMic() async {
    final phone = (await load()).inputs.where((d) => d.kind == PhoneAudioKind.builtin).firstOrNull;
    if (phone == null) return false;
    await setInput(phone);
    return true;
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
    final kind = output?.kind;
    try {
      if (isAndroid) {
        // Game audio mode: Android chooses (see the top of this file).
        if (gameAudioAtStart) return;
        final before = (AudioManager.instance.isSpeakerOutputPreferred, AudioManager.instance.isSpeakerOutputForced);
        await _speaker(
          preferred: kind != PhoneAudioKind.earpiece,
          force: kind == PhoneAudioKind.speaker,
        );
        // LiveKit's routing runs on its own thread: the exact device is set after it.
        final after = (AudioManager.instance.isSpeakerOutputPreferred, AudioManager.instance.isSpeakerOutputForced);
        if (before != after) await Future<void>.delayed(const Duration(milliseconds: 300));
        await _android.invokeMethod<bool>('setOutput', {
          'kind': switch (kind) {
            null => 'auto',
            PhoneAudioKind.speaker => 'speaker',
            PhoneAudioKind.earpiece => 'earpiece',
            PhoneAudioKind.bluetooth => 'bluetooth',
            _ => 'wired',
          },
          'address': output?.address,
        });
      } else if (isIOS) {
        await _speaker(
          preferred: kind != PhoneAudioKind.earpiece,
          force: kind == PhoneAudioKind.speaker,
        );
      }
    } catch (e) {
      debugPrint('Choosing where sound plays: $e');
    }
  }

  Future<void> _applyInput() async {
    try {
      if (isAndroid) {
        var id = input?.id;
        if (id == null) {
          // "Automatic" after a choice: the headset's microphone if there is one, else the phone's.
          final choices = await load();
          final now = choices.now?.kind;
          PhoneAudioDevice? of(PhoneAudioKind kind) => choices.inputs.where((d) => d.kind == kind).firstOrNull;
          id = ((now == PhoneAudioKind.bluetooth ? of(PhoneAudioKind.bluetooth) : null) ??
                  of(PhoneAudioKind.wired) ??
                  of(PhoneAudioKind.builtin))
              ?.id;
        }
        if (id != null) await rtc.Helper.selectAudioInput(id);
      } else if (isIOS) {
        var chosen = input;
        // "Automatic" with a Bluetooth headset: its microphone (the first one iOS lists).
        final auto = chosen == null && iphoneMicAutomatic && iphoneBluetoothMic;
        if (auto) {
          final name = (await load()).now?.name ?? '';
          chosen = PhoneAudioDevice(id: '$_bluetoothMicId$name', name: name, kind: PhoneAudioKind.bluetooth);
        }
        if (chosen != null && chosen.id.startsWith(_bluetoothMicId)) {
          // The headset's microphone appears once it's on its call profile: wait for iOS to list it.
          final name = chosen.name;
          PhoneAudioDevice? found;
          for (var i = 0; i < 10 && found == null; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            final listed = (await load()).inputs
                .where((d) => d.kind == PhoneAudioKind.bluetooth && !d.id.startsWith(_bluetoothMicId))
                .toList();
            found = listed.where((d) => d.name == name).firstOrNull ?? listed.firstOrNull;
          }
          if (found == null) {
            // "Automatic", and no microphone on it (a Bluetooth speaker): back to full sound and the phone's.
            if (auto && input == null && iphoneMicAutomatic) {
              iphoneBluetoothHasNoMic(name);
              await setIphoneBluetoothMic(false);
              await _iphone.invokeMethod<bool>('setInput');
              notifyListeners();
            }
            return;
          }
          // Still the one chosen: it's that microphone now.
          if (input?.id == chosen.id) input = found;
          chosen = found;
          notifyListeners();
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
            'Game audio mode plays voice like music: on headphones or Bluetooth when they’re connected, otherwise on '
            'the speaker. To pick the speaker or earpiece yourself, turn off game audio mode.',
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
      final same = outputs
          .where((d) => d.kind == playingOn.kind && (builtIn || d.name == playingOn.name))
          .firstOrNull;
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
    if (music != null && !inputs.any((d) => d.kind == PhoneAudioKind.bluetooth)) {
      inputs.add(
        PhoneAudioDevice(id: '$_bluetoothMicId${music.name}', name: music.name, kind: PhoneAudioKind.bluetooth),
      );
      inputNote =
          'Using your AirPods or headset’s microphone makes voice a call, as in other voice apps: the headset plays '
          'call-quality sound and iOS may turn your game down a little.';
    } else if (bluetoothMicByAutomatic) {
      inputNote = bluetoothMicTip;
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
