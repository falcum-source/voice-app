import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:livekit_client/livekit_client.dart';

/// The most a person can be turned up to (5 is five times as loud; see [_Boost] for how a browser does it).
const maxPersonVolume = 5.0;

/// The most a shared screen's sound can be turned up to: a browser's audio element only plays quieter than it comes.
const maxStreamVolume = 1.0;

/// Plays [track] at [volume] (1 as it comes), through the audio element LiveKit plays it with. Up to 1 that's the
/// element's own volume, as it always was; above 1 the element plays a turned-up copy of the sound ([_Boost]).
Future<void> setTrackVolume(RemoteAudioTrack track, double volume) async {
  final document = globalContext['document'] as JSObject;
  final id = 'livekit_audio_${track.getCid()}';
  final element = document.callMethod<JSObject?>('getElementById'.toJS, id.toJS);
  _forgetGone(document);
  _starting.remove(id);
  if (element == null) return;
  if (volume > 1) {
    // Resuming Web Audio can take seconds. A later mute, deafen or level
    // change wins, even if the browser eventually refuses to resume.
    final request = _starting[id] = Object();
    final boosted = await _boost(id, element, volume, request);
    if (_starting[id] != request) return;
    _starting.remove(id);
    if (boosted) return;
  }
  _unboost(id, element);
  element['volume'] = volume.clamp(0.0, 1.0).toJS;
}

/// The call ended: nothing is turned up any more.
void forgetTrackVolumes() {
  _starting.clear();
  for (final boost in _boosts.values) {
    boost.close();
  }
  _boosts.clear();
  _rest();
}

/// One person turned up past 100%. An audio element can't play louder than the sound it's given, so their sound goes
/// through Web Audio: a gain (how much louder), then a limiter (a compressor with a high ratio, so their loud moments
/// are held just under full volume instead of crackling), and LiveKit's own audio element plays the result in place of
/// the sound as it came. Playing still goes through that element, so the speakers or headphones picked in Settings,
/// the browser's echo cancellation and deafening work as they did. Back at 100% or lower, the element gets the sound
/// as it came again and nothing here is used.
class _Boost {
  _Boost(this.original, this.source, this.gain, this.limiter, this.level, this.out, this.keep);

  /// Their sound as it came (what LiveKit gave the element).
  final JSObject original;
  final JSObject source;
  final JSObject gain;
  final JSObject limiter;
  final JSObject level;
  final JSObject out;

  /// Chrome only passes a call's sound on to Web Audio while an audio element has it too; this silent one does.
  final JSObject keep;

  /// The turned-up sound, which the element plays; its id tells whether the element still has it.
  JSObject get stream => out['stream'] as JSObject;
  String get streamId => _idOf(stream)!;

  void close() {
    for (final node in [source, gain, limiter, level]) {
      try {
        node.callMethod<JSAny?>('disconnect'.toJS);
      } catch (_) {}
    }
    keep['srcObject'] = null;
  }
}

/// Who's turned up, by their audio element's id.
final _boosts = <String, _Boost>{};
final _starting = <String, Object>{};
JSObject? _context;

String? _idOf(JSObject? stream) => (stream?['id'] as JSString?)?.toDart;

// The limiter: sound above -2 dB is turned down 20 to 1, so nothing gets past about -2 dB however far someone is turned
// up. A browser's compressor also turns everything up by a fixed amount to make up for what it takes off (the Web
// Audio standard: what full volume loses, to the power 0.6); [_levelAfter] takes exactly that off again, so sound under
// the limit comes out as loud as the gain made it, and 101% isn't a step louder than 100%.
const _limitDb = -2.0;
const _limitRatio = 20.0;
const _levelAfter = 0.8771; // 10^(-(0.6 × 2 × (1 − 1/20)) / 20): -1.14 dB

/// The audio context the turned-up sound runs in, running; null if the browser won't start one (it wants a click or
/// a key first, or has no Web Audio), in which case people play as they come.
Future<JSObject?> _running() async {
  try {
    final context = _context ??= (globalContext['AudioContext'] as JSFunction).callAsConstructor<JSObject>(
      JSObject()..['latencyHint'] = 'interactive'.toJS,
    );
    // Always asked, also when it says it's running: a rest ([_rest]) asked for a moment ago may not have happened yet.
    await context.callMethod<JSPromise<JSAny?>>('resume'.toJS).toDart.timeout(const Duration(seconds: 2));
    return (context['state'] as JSString).toDart == 'running' ? context : null;
  } catch (_) {
    return null;
  }
}

/// Nobody's turned up: the audio context does nothing until someone is again.
void _rest() {
  if (_boosts.isNotEmpty) return;
  try {
    _context?.callMethod<JSAny?>('suspend'.toJS);
  } catch (_) {}
}

void _setParam(JSObject node, String name, double value) => (node[name] as JSObject)['value'] = value.toJS;

/// Plays [element]'s person at [volume] (above 1). False if it couldn't be done; they then play as they come.
Future<bool> _boost(String id, JSObject element, double volume, Object request) async {
  try {
    var boost = _boosts[id];
    // LiveKit gave the element their sound again (or made a new element): what was set up no longer plays.
    if (boost != null && _idOf(element['srcObject'] as JSObject?) != boost.streamId) {
      _boosts.remove(id)?.close();
      boost = null;
    }
    if (boost == null) {
      final original = element['srcObject'] as JSObject?;
      final originalId = _idOf(original);
      if (original == null || originalId == null) return false;
      final context = await _running();
      if (context == null || _starting[id] != request) return false;
      // Meanwhile another call may have set it up, or the element may have got another sound or left the page.
      boost = _boosts[id];
      if (boost == null) {
        if (_idOf(element['srcObject'] as JSObject?) != originalId) return false;
        final document = globalContext['document'] as JSObject;
        final keep = document.callMethod<JSObject>('createElement'.toJS, 'audio'.toJS);
        keep['muted'] = true.toJS;
        keep['srcObject'] = original;
        final source = context.callMethod<JSObject>('createMediaStreamSource'.toJS, original);
        final gain = context.callMethod<JSObject>('createGain'.toJS);
        final limiter = context.callMethod<JSObject>('createDynamicsCompressor'.toJS);
        _setParam(limiter, 'threshold', _limitDb);
        _setParam(limiter, 'knee', 0);
        _setParam(limiter, 'ratio', _limitRatio);
        _setParam(limiter, 'attack', .002);
        _setParam(limiter, 'release', .1);
        final level = context.callMethod<JSObject>('createGain'.toJS);
        _setParam(level, 'gain', _levelAfter);
        final out = context.callMethod<JSObject>('createMediaStreamDestination'.toJS);
        source.callMethod<JSAny?>('connect'.toJS, gain);
        gain.callMethod<JSAny?>('connect'.toJS, limiter);
        limiter.callMethod<JSAny?>('connect'.toJS, level);
        level.callMethod<JSAny?>('connect'.toJS, out);
        boost = _Boost(original, source, gain, limiter, level, out, keep);
        _boosts[id] = boost;
        _setParam(gain, 'gain', volume);
        element['srcObject'] = boost.stream;
        _play(element);
        _play(keep);
      }
    }
    _setParam(boost.gain, 'gain', volume);
    element['volume'] = 1.toJS;
    return true;
  } catch (_) {
    _unboost(id, element);
    return false;
  }
}

/// Starts [element] playing (it does by itself where the browser lets it; this is for where it waits to be asked).
void _play(JSObject element) {
  try {
    final playing = element.callMethod<JSPromise<JSAny?>?>('play'.toJS);
    if (playing != null) unawaited(playing.toDart.then<void>((_) {}, onError: (Object _) {}));
  } catch (_) {}
}

/// [element]'s person plays as they come again.
void _unboost(String id, JSObject element) {
  final boost = _boosts.remove(id);
  if (boost == null) return;
  try {
    if (_idOf(element['srcObject'] as JSObject?) == boost.streamId) {
      element['srcObject'] = boost.original;
      _play(element);
    }
  } catch (_) {}
  boost.close();
  _rest();
}

/// People who left (LiveKit took their audio element off the page) aren't kept.
void _forgetGone(JSObject document) {
  if (_boosts.isEmpty) return;
  for (final id in _boosts.keys.toList()) {
    if (document.callMethod<JSObject?>('getElementById'.toJS, id.toJS) == null) _boosts.remove(id)?.close();
  }
  _rest();
}

/// Asks the browser once more to play everyone who's heard already as you join, in case it held them back. LiveKit's
/// `Room.startAudio` does the same, but also makes a Web Audio engine it plays nothing with, only to ask whether it runs,
/// and that one keeps the computer's sound output and the processor awake for as long as the page is open. Who comes
/// later is played as they come. False in Safari and on a phone, whose browsers have more rules about sound: LiveKit's
/// own way there, as it always was.
bool playCallSound() {
  final navigator = globalContext['navigator'] as JSObject;
  final agent = (navigator['userAgent'] as JSString).toDart;
  final google = (navigator['vendor'] as JSString?)?.toDart == 'Google Inc.'; // Chrome, Edge and the like
  // (background.js goes by the same.)
  if (agent.contains('Android') || !(google || agent.contains('Firefox/'))) return false;
  final document = globalContext['document'] as JSObject;
  final heard = document.callMethod<JSObject>('querySelectorAll'.toJS, '#livekit_audio_container audio'.toJS);
  final count = (heard['length'] as JSNumber).toDartInt;
  for (var i = 0; i < count; i++) {
    _play(heard.callMethod<JSObject>('item'.toJS, i.toJS));
  }
  return true;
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

/// Whether one of the page's videos is in the browser's own small window, which is seen while the tab isn't. The players
/// ask for no button for it, but some browsers and extensions have one all the same.
bool videoPoppedOut() =>
    (globalContext['document'] as JSObject)['pictureInPictureElement'].isDefinedAndNotNull;
