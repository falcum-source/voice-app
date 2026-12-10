// The website has no choice of WebRTC library (see webrtc_library.dart).
String? trialName() => null;

String? testNote({required bool trial}) => null;

String inUse() => 'usual';

String chosen() => 'usual';

Future<void> choose(String choice) async {}

Future<void> restart() async {}
