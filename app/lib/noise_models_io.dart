// DeepFilterNet's models for the noise removal in the Windows and Android apps (native/mic_cleanup.h): Standard uses
// DeepFilterNet3_onnx.tar.gz (8 MB), Test DeepFilterNet3_ll_onnx.tar.gz (36 MB). They aren't in the apps (the
// downloads would go over GitHub's 100 MB file limit on the deploy branch): the build puts them on the site (web/dfn/,
// native/dfn/fetch-models.sh), and the app fetches the one it needs the first time it's chosen, checks it against the
// same checksums, and keeps it next to its data. Until it's there, RNNoise cleans. The iPhone app has them built in.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'state.dart' show builtInServer;

const _models = {
  0: ('DeepFilterNet3_onnx.tar.gz', 'c94d91f70911001c946e0fabb4aa9adc37045f45a03b56008cb0c8244cb63616'),
  2: ('DeepFilterNet3_ll_onnx.tar.gz', '5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a'),
};

bool get _needsModels =>
    defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.android;

Future<String> _dir() async => '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}dfn';

final _fetching = <int, Future<bool>>{};


/// The folder with the noise removal [engine]'s model if it's here already; null if it isn't, or it needs none (Speed).
Future<String?> noiseModelDirIfHere(int engine) async {
  final model = _models[engine];
  if (!_needsModels || model == null) return null;
  try {
    final dir = await _dir();
    // Checked when it was fetched.
    return await File('$dir${Platform.pathSeparator}${model.$1}').exists() ? dir : null;
  } catch (_) {
    return null;
  }
}

/// Fetches the noise removal [engine]'s model if it isn't here, and gives its folder; null if it needs none or it
/// couldn't be fetched (then RNNoise cleans, and it's tried again next time). One fetch at a time per model.
Future<String?> fetchNoiseModel(int engine) async {
  final model = _models[engine];
  if (!_needsModels || model == null) return null;
  try {
    final here = await noiseModelDirIfHere(engine);
    if (here != null) return here;
    final dir = await _dir();
    final file = File('$dir${Platform.pathSeparator}${model.$1}');
    final fetched = await (_fetching[engine] ??= _fetch(file, model.$1, model.$2).whenComplete(
      () => _fetching.remove(engine),
    ));
    return fetched ? dir : null;
  } catch (error) {
    debugPrint('Noise removal model: $error');
    return null;
  }
}

Future<bool> _fetch(File file, String name, String sha256Hex) async {
  final response = await http.get(Uri.parse('$builtInServer/dfn/$name'));
  if (response.statusCode != 200) {
    debugPrint('Noise removal model $name: ${response.statusCode}');
    return false;
  }
  final bytes = response.bodyBytes;
  // Checked away from the app's own thread (36 MB takes a moment).
  final sum = await compute((Uint8List data) => sha256.convert(data).toString(), bytes);
  if (sum != sha256Hex) {
    debugPrint('Noise removal model $name: not the expected file');
    return false;
  }
  await file.parent.create(recursive: true);
  final part = File('${file.path}.part');
  await part.writeAsBytes(bytes, flush: true);
  await part.rename(file.path);
  return true;
}
