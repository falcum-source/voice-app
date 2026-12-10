// The website has no choice of WebRTC library (see webrtc_library.dart).
import 'webrtc_library.dart' show TrialLibrary;

List<TrialLibrary> trials() => const [];

String? usualTestNote() => null;

String inUse() => 'usual';

String chosen() => 'usual';

Future<void> choose(String choice) async {}

Future<void> restart() async {}
