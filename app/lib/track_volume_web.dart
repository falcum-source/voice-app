import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:livekit_client/livekit_client.dart';

/// The most a person can be turned up to: a browser can only play them quieter than they come.
const maxPersonVolume = 1.0;

/// Plays [track] at [volume] (1 as it comes), through the audio element LiveKit plays it with.
Future<void> setTrackVolume(RemoteAudioTrack track, double volume) async {
  final document = globalContext['document'] as JSObject;
  final element = document.callMethod<JSObject?>('getElementById'.toJS, 'livekit_audio_${track.getCid()}'.toJS);
  element?['volume'] = volume.clamp(0.0, 1.0).toJS;
}

bool _videoPlayersSilenced = false;

/// Keeps the website's video players silent. LiveKit gives a shared screen's picture and its sound one media stream
/// (a camera's and the microphone's too), and flutter_webrtc's web video player plays any sound in the stream it's
/// given through an audio element of its own, in its "html_webrtc_audio_manager_list". So each player showing a
/// stream (the call's tile, the mini player) played its sound once more, on top of LiveKit's own audio element, and
/// regardless of its volume, the stream being muted or you being deafened: watching a stream played it two or three
/// times over. LiveKit's audio elements (livekit_audio_…) are the only ones that should play; every audio element put
/// in the players' list is muted as it arrives.
void silenceVideoPlayers() {
  if (_videoPlayersSilenced) return;
  final document = globalContext['document'] as JSObject?;
  final body = document?['body'] as JSObject?;
  if (document == null || body == null) return;
  _videoPlayersSilenced = true;
  final mutationObserver = globalContext['MutationObserver'] as JSFunction;
  JSObject watch(JSObject target, void Function() changed) {
    final observer = mutationObserver.callAsConstructor<JSObject>(((JSAny? _, JSAny? _) => changed()).toJS);
    observer.callMethod<JSAny?>('observe'.toJS, target, JSObject()..['childList'] = true.toJS);
    return observer;
  }

  void muteAll(JSObject list) {
    final audio = list.callMethod<JSObject>('querySelectorAll'.toJS, 'audio'.toJS);
    final count = (audio['length'] as JSNumber).toDartInt;
    for (var i = 0; i < count; i++) {
      final element = audio.callMethod<JSObject>('item'.toJS, i.toJS);
      if ((element['muted'] as JSBoolean?)?.toDart != true) element['muted'] = true.toJS;
    }
  }

  // The list is put on the page (straight in its body) by the first player given a stream with sound, and stays.
  JSObject? bodyWatch;
  bool findList() {
    final list = document.callMethod<JSObject?>('getElementById'.toJS, 'html_webrtc_audio_manager_list'.toJS);
    if (list == null) return false;
    bodyWatch?.callMethod<JSAny?>('disconnect'.toJS);
    muteAll(list);
    watch(list, () => muteAll(list));
    return true;
  }

  if (!findList()) bodyWatch = watch(body, findList);
}
