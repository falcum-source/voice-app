// The voice connection: joining and leaving a room, mute, deafen, who's talking, and keeping the call alive
// in the background on Android.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api.dart';
import 'audio_mode.dart';

class VoiceMember {
  VoiceMember({required this.id, required this.name, required this.speaking, required this.muted, required this.isYou});
  final String id;
  final String name;
  final bool speaking;
  final bool muted;
  final bool isYou;
}

class VoiceController extends ChangeNotifier {
  Room? _room;
  EventsListener<RoomEvent>? _events;
  String? roomId;
  String? roomName;
  String? groupId;
  bool connecting = false;
  bool reconnecting = false;
  bool micOn = true;
  bool deafened = false;
  String? error;
  Set<String> _blocked = {};

  bool get connected => _room != null;

  set blocked(Set<String> ids) {
    _blocked = ids;
    _applyListening();
    notifyListeners();
  }

  List<VoiceMember> get members {
    final room = _room;
    if (room == null) return [];
    final local = room.localParticipant;
    return [
      if (local != null) VoiceMember(id: local.identity, name: local.name, speaking: local.isSpeaking && micOn, muted: !micOn, isYou: true),
      for (final p in room.remoteParticipants.values)
        VoiceMember(id: p.identity, name: p.name.isEmpty ? 'Someone' : p.name, speaking: p.isSpeaking, muted: p.isMuted, isYou: false),
    ];
  }

  Future<void> join(Api api, {required String groupId, required String roomId, required String roomName, required bool gameAudio}) async {
    if (this.roomId == roomId && (connected || connecting)) return;
    await leave();
    connecting = true;
    error = null;
    this.roomId = roomId;
    this.roomName = roomName;
    this.groupId = groupId;
    notifyListeners();
    try {
      if (isPhone && !(await Permission.microphone.request()).isGranted) {
        throw ApiException(0, 'Allow microphone access in your phone’s settings to talk.');
      }
      await applyAudioMode(gameAudio: gameAudio);
      final pass = await api.voicePass(roomId);
      final room = Room(
        roomOptions: const RoomOptions(
          defaultAudioCaptureOptions: AudioCaptureOptions(echoCancellation: true, noiseSuppression: true, autoGainControl: true),
          defaultAudioPublishOptions: AudioPublishOptions(dtx: true),
        ),
      );
      _events = room.createListener()
        ..on<RoomDisconnectedEvent>((event) {
          if (_room == room) {
            error = event.reason == DisconnectReason.participantRemoved ? 'You were removed from voice.' : null;
            _cleanUp();
          }
        })
        ..on<RoomReconnectingEvent>((_) => _set(() => reconnecting = true))
        ..on<RoomReconnectedEvent>((_) => _set(() => reconnecting = false))
        ..on<TrackSubscribedEvent>((_) => _applyListening())
        ..on<TrackPublishedEvent>((_) => _applyListening())
        ..on<ParticipantConnectedEvent>((_) => notifyListeners())
        ..on<ParticipantDisconnectedEvent>((_) => notifyListeners())
        ..on<ActiveSpeakersChangedEvent>((_) => notifyListeners())
        ..on<TrackMutedEvent>((_) => notifyListeners())
        ..on<TrackUnmutedEvent>((_) => notifyListeners());
      await room.connect(pass.url, pass.token);
      _room = room;
      await room.localParticipant?.setMicrophoneEnabled(micOn && !deafened);
      if (kIsWeb) await room.startAudio();
      _applyListening();
      await _keepAliveInBackground(true);
    } catch (e) {
      error = e is ApiException ? e.message : 'Couldn’t join voice: $e';
      await _room?.disconnect();
      _cleanUp();
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  Future<void> leave() async {
    final room = _room;
    _room = null;
    await room?.disconnect();
    _cleanUp();
  }

  void _cleanUp() {
    _events?.dispose();
    _events = null;
    _room?.dispose();
    _room = null;
    roomId = null;
    roomName = null;
    groupId = null;
    reconnecting = false;
    unawaited(_keepAliveInBackground(false));
    notifyListeners();
  }

  Future<void> toggleMic() async {
    if (deafened) {
      return toggleDeafen();
    }
    micOn = !micOn;
    notifyListeners();
    await _room?.localParticipant?.setMicrophoneEnabled(micOn);
  }

  /// Deafened: you hear no one, and you're muted too (like Discord).
  Future<void> toggleDeafen() async {
    deafened = !deafened;
    if (!deafened && !micOn) micOn = true;
    notifyListeners();
    _applyListening();
    await _room?.localParticipant?.setMicrophoneEnabled(micOn && !deafened);
  }

  /// Turns each person's audio on or off: off for everyone while deafened, and always off for people you blocked.
  void _applyListening() {
    final room = _room;
    if (room == null) return;
    for (final person in room.remoteParticipants.values) {
      final listen = !deafened && !_blocked.contains(person.identity);
      for (final publication in person.audioTrackPublications) {
        if (listen) {
          publication.enable();
        } else {
          publication.disable();
        }
      }
    }
  }

  void _set(VoidCallback change) {
    change();
    notifyListeners();
  }

  // Android stops apps that use the microphone in the background unless they show a notification. This keeps the
  // call going while you're in a game. (iPhone keeps it going through the "audio" background mode instead.)
  Future<void> _keepAliveInBackground(bool on) async {
    if (!isAndroid) return;
    try {
      if (!on) {
        await FlutterForegroundTask.stopService();
        return;
      }
      await FlutterForegroundTask.requestNotificationPermission();
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'voice',
          channelName: 'Voice chat',
          channelDescription: 'Shown while you are in a voice room.',
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      await FlutterForegroundTask.startService(
        serviceTypes: [ForegroundServiceTypes.microphone, ForegroundServiceTypes.mediaPlayback],
        notificationTitle: 'In voice${roomName == null ? '' : ': $roomName'}',
        notificationText: 'Tap to open',
      );
    } catch (e) {
      debugPrint('Background service: $e');
    }
  }
}
