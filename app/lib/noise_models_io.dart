// DeepFilterNet's models for the noise removal in the Windows and Android apps (native/mic_cleanup.h): Lighter uses
// DeepFilterNet3_onnx.tar.gz (8 MB), Standard DeepFilterNet3_ll_onnx.tar.gz (36 MB). They aren't in the apps (the
// downloads would go over GitHub's 100 MB file limit on the deploy branch): the build puts them on the site (web/dfn/,
// native/dfn/fetch-models.sh), and the app fetches the one it needs the first time it's chosen, checks it against the
// same checksums, and keeps it next to its data. Until it's there, RNNoise cleans. The iPhone app has them built in.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'state.dart' show builtInServer;

typedef _Model = ({String name, String checksum, int size});

const _models = <int, _Model>{
  0: (
    name: 'DeepFilterNet3_onnx.tar.gz',
    checksum: 'c94d91f70911001c946e0fabb4aa9adc37045f45a03b56008cb0c8244cb63616',
    size: 7983136,
  ),
  2: (
    name: 'DeepFilterNet3_ll_onnx.tar.gz',
    checksum: '5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a',
    size: 36359660,
  ),
};

// build-apps.sh links DeepFilterNet only on arm64 Android. Other Android
// builds run RNNoise and would spend call bandwidth on a model they can't use.
bool get androidNoiseModels => testAndroidNoiseModels ?? Abi.current() == Abi.androidArm64;
@visibleForTesting
bool? testAndroidNoiseModels;
bool get _needsModels =>
    defaultTargetPlatform == TargetPlatform.windows ||
    (defaultTargetPlatform == TargetPlatform.android && androidNoiseModels);

Future<String> _dir() async => '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}dfn';

final _fetching = <int, Future<bool>>{};

@visibleForTesting
Future<bool> fetchModelOnce(int engine, Future<bool> Function() fetch) =>
    _fetching[engine] ??= fetch().whenComplete(() {
      // Returning remove's value here would make the download wait on its own future.
      _fetching.remove(engine);
    });

/// The folder with the noise removal [engine]'s model if it's here already; null if it isn't, or it needs none (Speed).
Future<String?> noiseModelDirIfHere(int engine) async {
  final model = _models[engine];
  if (!_needsModels || model == null) return null;
  try {
    final dir = await _dir();
    // Checked when fetched. A truncated cache file should be fetched again.
    final stat = await File('$dir${Platform.pathSeparator}${model.name}').stat();
    return stat.type == FileSystemEntityType.file && stat.size == model.size ? dir : null;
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
    final file = File('$dir${Platform.pathSeparator}${model.name}');
    final fetched = await fetchModelOnce(engine, () => compute(_fetch, (file.path, model)));
    return fetched ? dir : null;
  } catch (error) {
    debugPrint('Noise removal model: $error');
    return null;
  }
}

// Keep network chunks, hashing and disk writes off the UI isolate during a call.
Future<bool> _fetch((String, _Model) request) async {
  final (path, (:name, :checksum, :size)) = request;
  final client = http.Client();
  const timeout = Duration(seconds: 30);
  try {
    final url = Uri.parse('$builtInServer/dfn/$name');
    final response = await client.send(http.Request('GET', url)).timeout(timeout);
    if (response.statusCode != 200) {
      debugPrint('Noise removal model $name: ${response.statusCode}');
      return false;
    }
    return await saveNoiseModel(File(path), response.stream.timeout(timeout), checksum, size);
  } finally {
    client.close();
  }
}

/// Keep only a chunk in memory and make the model visible to native code only once verified.
@visibleForTesting
Future<bool> saveNoiseModel(File file, Stream<List<int>> data, String checksum, int size) async {
  final part = File('${file.path}.part');
  await file.parent.create(recursive: true);
  final output = await part.open(mode: FileMode.write);
  var complete = false;
  try {
    try {
      var received = 0;
      final chunks = data.asyncMap((chunk) async {
        received += chunk.length;
        if (received > size) throw const FormatException('Oversized noise removal model');
        await output.writeFrom(chunk);
        return chunk;
      });
      final digest = await sha256.bind(chunks).single;
      if (received != size || digest.toString() != checksum) return false;
      await output.flush();
    } finally {
      await output.close();
    }
    await part.rename(file.path);
    complete = true;
    return true;
  } finally {
    if (!complete && await part.exists()) await part.delete();
  }
}
