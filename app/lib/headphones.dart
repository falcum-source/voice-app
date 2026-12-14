// Whether sound plays on headphones or a headset right now. Echo cancellation follows it (VoiceController
// .checkHeadphones): off with headphones (the microphone can't hear the call, and the canceller only spoils your
// voice then), on without (so friends don't hear themselves through your speakers). It isn't a setting any more.
//  * Windows app: the output's form factor as Windows knows it (headphones or headset), else its name.
//  * Android and iPhone apps: where the phone plays sound now (wired, Bluetooth or USB headphones).
//  * Browsers: the name of the output in use (or, where a browser lists no outputs, of the microphone).
import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart' show Hardware, MediaDevice;

import 'audio_mode.dart';
import 'desktop.dart';
import 'phone_audio.dart';

/// Words in a sound device's name that mean headphones or a headset (English, Dutch, French, German, Spanish, Italian).
final _headphoneWords = RegExp(
  r'head ?phone|head ?set|ear ?phone|ear ?bud|\bbuds\b|airpods|earpods|hands-?free|in-ear|'
  r'hoofdtelefoon|oortjes|oordopjes|casque|[ée]couteurs|kopfh[öo]rer|auricular|cuffie',
  caseSensitive: false,
);

/// Whether a device called [name] sounds like headphones or a headset.
bool headphoneName(String name) => _headphoneWords.hasMatch(name);

/// Whether sound plays on headphones or a headset now. [outputId] is the output picked in Settings (null: the
/// system's default), [inputId] the microphone. False when it can't be told (echo cancellation then stays on).
Future<bool> usingHeadphones({String? outputId, String? inputId}) async {
  try {
    if (isIOS) return await iphoneHeadset();
    if (isAndroid) {
      final kind = (await PhoneAudio.instance.load()).now?.kind;
      return kind == PhoneAudioKind.wired || kind == PhoneAudioKind.bluetooth || kind == PhoneAudioKind.usb;
    }
    if (Desktop.available) {
      final device = await Desktop.outputDevice(outputId);
      if (device != null) {
        final (form, name) = device;
        // 3: headphones, 5: headset (EndpointFormFactor).
        return form == 3 || form == 5 || headphoneName(name);
      }
    }
    // Browsers (and anything else): by name.
    // Both audioInputs() and audioOutputs() enumerate every device. Use one
    // snapshot even when the browser only supplies microphone labels.
    return headphonesFromDevices(await Hardware.instance.enumerateDevices(), outputId: outputId, inputId: inputId);
  } catch (e) {
    debugPrint('Headphones check: $e');
    return false;
  }
}

@visibleForTesting
bool headphonesFromDevices(List<MediaDevice> devices, {String? outputId, String? inputId}) {
  final output = _pick(devices.where((d) => d.kind == 'audiooutput'), outputId);
  if (output != null && output.label.isNotEmpty) return headphoneName(output.label);
  final input = _pick(devices.where((d) => d.kind == 'audioinput'), inputId);
  return input != null && headphoneName(input.label);
}

/// The device [id], else the browser's "default" entry (named "Default - ..." after the real one), else the first.
MediaDevice? _pick(Iterable<MediaDevice> list, String? id) =>
    list.where((d) => d.deviceId == id).firstOrNull ??
    list.where((d) => d.deviceId == 'default').firstOrNull ??
    list.firstOrNull;
