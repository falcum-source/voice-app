// Android: voice stops soon after you leave the app when Android limits the app in the background (its battery use
// set to "Restricted"). The "In voice" notification doesn't get past that; only a call Android knows about does
// (VoiceCall.kt, with game audio mode off). So when you come back to the app after leaving it in voice, and the app is
// limited, a popup says why voice stopped and opens the app's settings to allow it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'audio_mode.dart' show isAndroid;
import 'state.dart';
import 'ui/theme.dart' show appName;

const _voice = MethodChannel('destinova/voice');

/// Starts watching. [show] shows the popup (it needs the app's screen); it's shown at most once each time the app runs.
void watchBackgroundLimits(AppState state, void Function() show) {
  if (!isAndroid) return;
  var leftInVoice = false;
  var shown = false;
  AppLifecycleListener(
    onHide: () {
      final voice = state.voice;
      // Kept going as a call, voice isn't stopped by the limit.
      leftInVoice = (voice.connected || voice.connecting) && !voice.phoneCall;
    },
    onResume: () async {
      state.voice.resumeBackgroundVoice();
      if (!leftInVoice || shown) return;
      leftInVoice = false;
      try {
        if (await _voice.invokeMethod<bool>('restricted') != true) return;
      } catch (_) {
        return;
      }
      shown = true;
      show();
    },
  );
}

Future<void> askToLiftBackgroundLimit(BuildContext context) async {
  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Voice stops when you leave the app'),
      content: Text(
        'Android is limiting $appName in the background, so your mic and sound stop soon after you switch away.\n\n'
        'Open settings, tap Battery (or App battery usage) and choose Unrestricted.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open settings')),
      ],
    ),
  );
  if (open == true) unawaited(_voice.invokeMethod('openAppSettings').catchError((Object _) {}));
}
